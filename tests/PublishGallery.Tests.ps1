[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Pester assigns fixtures in BeforeDiscovery/BeforeAll and consumes them in It blocks; PSScriptAnalyzer cannot follow that scope.')]
param ()

# Runs publish-gallery.yml's 'Publish the module' body against stubbed gh and PSResourceGet
# commands. A function shadows an executable or cmdlet of the same name (measured 2026-11-28),
# so the body runs unchanged. Each stub appends one JSON line per call to $env:STUB_LOG, so a
# case asserts what was called, not only the exit code: "no upload attempted" is checked directly.

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'WorkflowStep.Helpers.ps1')
    $workflowPath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath '.github/workflows/publish-gallery.yml'
    $body = Get-WorkflowStepBody -Path $workflowPath -Id 'publish'

    # THE BODY IMPORTS THE PINNED PSResourceGet; THE SUITE SATISFIES IT WITH WHATEVER VERSION THIS HOST HAS
    $hostPSResourceGet = (Get-Module -Name 'Microsoft.PowerShell.PSResourceGet' -ListAvailable | Sort-Object -Property 'Version' -Descending | Select-Object -First 1).Version.ToString()

    $prelude = @(
        'function Write-StubCall ([System.Collections.IDictionary] $Record) {'
        '    $Record | ConvertTo-Json -Depth 5 -Compress | Add-Content -Path $env:STUB_LOG -Encoding ''utf8'''
        '}'
        'function gh {'
        '    $config = Get-Content -Path $env:STUB_CONFIG -Raw | ConvertFrom-Json'
        '    Write-StubCall -Record ([ordered] @{ Command = ''gh''; Args = @($args) })'
        '    $global:LASTEXITCODE = 0'
        '    switch ($args[1]) {'
        '        ''view'' {'
        '            if ($config.ReleaseMissing) {'
        '                [System.Console]::Error.WriteLine(''release not found'')'
        '                $global:LASTEXITCODE = 1'
        '                return'
        '            }'
        '            $assets = @($config.Assets | ForEach-Object -Process { @{ name = $_ } })'
        '            return (@{ isImmutable = [System.Boolean] $config.Immutable; assets = $assets } | ConvertTo-Json -Depth 5 -Compress)'
        '        }'
        '        ''download'' {'
        '            $pattern = $args[[System.Array]::IndexOf($args, ''--pattern'') + 1]'
        '            $dir = $args[[System.Array]::IndexOf($args, ''--dir'') + 1]'
        '            Copy-Item -LiteralPath $config.ZipPath -Destination (Join-Path -Path $dir -ChildPath $pattern)'
        '        }'
        '        ''verify-asset'' {'
        '            $global:LASTEXITCODE = [System.Int32] $config.VerifyExit'
        '        }'
        '    }'
        '}'
        'function Find-PSResource {'
        '    [CmdletBinding()]'
        '    param ($Name, $Version, $Repository)'
        '    $config = Get-Content -Path $env:STUB_CONFIG -Raw | ConvertFrom-Json'
        '    Write-StubCall -Record ([ordered] @{ Command = ''Find-PSResource''; Name = $Name; Version = $Version; Repository = $Repository })'
        '    switch ($config.Find) {'
        '        ''found'' { return [PSCustomObject] @{ Name = $Name; Version = $Version } }'
        '        ''missing'' {'
        '            Write-Error -Message ''Package could not be found'' -ErrorId ''PackageNotFound'' -Category ''ObjectNotFound'''
        '            Write-Error -Message ''Package does not exist on the server'' -ErrorId ''FindVersionConvertToPSResourceFailure'' -Category ''InvalidResult'''
        '        }'
        '        ''error'' { Write-Error -Message ''Response status code does not indicate success: 503'' -ErrorId ''HttpRequestFailure'' -Category ''ConnectionError'' }'
        '    }'
        '}'
        'function Install-PSResource {'
        '    [CmdletBinding()]'
        '    param ($Name, $Version, $Repository, [System.Management.Automation.SwitchParameter] $TrustRepository, $Scope)'
        '    $config = Get-Content -Path $env:STUB_CONFIG -Raw | ConvertFrom-Json'
        '    Write-StubCall -Record ([ordered] @{ Command = ''Install-PSResource''; Name = $Name; Version = $Version; Repository = $Repository })'
        '    if (@($config.InstallFails) -contains $Name) { throw (''No match was found for {0}'' -f $Name) }'
        '}'
        'function Publish-PSResource {'
        '    [CmdletBinding()]'
        '    param ($Path, $Repository, $ApiKey, [System.Management.Automation.SwitchParameter] $SkipDependenciesCheck, [System.Management.Automation.SwitchParameter] $SkipModuleManifestValidate)'
        '    $config = Get-Content -Path $env:STUB_CONFIG -Raw | ConvertFrom-Json'
        '    Write-StubCall -Record ([ordered] @{ Command = ''Publish-PSResource''; Path = $Path; Repository = $Repository; ApiKey = $ApiKey; Bound = @($PSBoundParameters.Keys) })'
        '    if ($config.PublishFails) { throw ''The package version already exists or the key is not authorized'' }'
        '}'
    ) -join "`n"

    # FIXTURE MODULES, EACH ZIPPED AS CreateBuildArtifact DOES: Staging/* , SO THE ZIP HOLDS A Fixture/ FOLDER
    function New-FixtureZip ([System.String] $Label, [System.String[]] $ManifestLines, [System.Management.Automation.SwitchParameter] $NoManifest) {
        $staging = Join-Path -Path $TestDrive -ChildPath ('staging-{0}' -f $Label)
        $moduleDir = Join-Path -Path $staging -ChildPath 'Fixture'
        New-Item -Path $moduleDir -ItemType 'Directory' -Force | Out-Null
        Set-Content -Path (Join-Path -Path $moduleDir -ChildPath 'Fixture.psm1') -Value 'function Get-Fixture { 1 }' -Encoding 'utf8'
        if (-not $NoManifest) {
            Set-Content -Path (Join-Path -Path $moduleDir -ChildPath 'Fixture.psd1') -Value ($ManifestLines -join "`n") -Encoding 'utf8'
        }
        $zip = Join-Path -Path $TestDrive -ChildPath ('{0}.zip' -f $Label)
        Compress-Archive -Path (Join-Path -Path $staging -ChildPath '*') -DestinationPath $zip -Force
        $zip
    }
    function Get-ManifestLines ([System.String] $Version = '1.2.3', [System.String[]] $Extra = @(), [System.String[]] $PSData = @()) {
        @(
            '@{'
            "    ModuleVersion = '$Version'"
            "    RootModule = 'Fixture.psm1'"
            "    GUID = '0b1d9a4c-2f53-4c2e-9a0e-3c1f6f4b7a11'"
            "    FunctionsToExport = @('Get-Fixture')"
        ) + $Extra + @(
            '    PrivateData = @{ PSData = @{'
        ) + $PSData + @(
            '    } }'
            '}'
        )
    }
    $zips = @{
        Good             = New-FixtureZip -Label 'good' -ManifestLines (Get-ManifestLines)
        WrongVersion     = New-FixtureZip -Label 'wrong-version' -ManifestLines (Get-ManifestLines -Version '1.2.4')
        Prerelease       = New-FixtureZip -Label 'prerelease' -ManifestLines (Get-ManifestLines -PSData @("        Prerelease = 'beta1'"))
        NoManifest       = New-FixtureZip -Label 'no-manifest' -NoManifest
        RequiredModules  = New-FixtureZip -Label 'required' -ManifestLines (Get-ManifestLines -Extra @(
                "    RequiredModules = @("
                "        'Plain'"
                "        @{ ModuleName = 'Minimum'; ModuleVersion = '1.0.0' }"
                "        @{ ModuleName = 'Exact'; RequiredVersion = '2.0.0' }"
                "    )"
            ))
        MaximumOnly      = New-FixtureZip -Label 'maximum-only' -ManifestLines (Get-ManifestLines -Extra @(
                "    RequiredModules = @('Plain', @{ ModuleName = 'Capped'; MaximumVersion = '3.0.0' })"
            ))
        MinimumAndMaximum = New-FixtureZip -Label 'minimum-and-maximum' -ManifestLines (Get-ManifestLines -Extra @(
                "    RequiredModules = @(@{ ModuleName = 'Ranged'; ModuleVersion = '1.0.0'; MaximumVersion = '1.9.9' })"
            ))
    }
    # THE UNZIPPED MANIFESTS, FOR THE HARNESS SIDE OF THE DRIFT CHECK
    $stagedManifest = @{
        RequiredModules   = Join-Path -Path $TestDrive -ChildPath 'staging-required/Fixture/Fixture.psd1'
        MaximumOnly       = Join-Path -Path $TestDrive -ChildPath 'staging-maximum-only/Fixture/Fixture.psd1'
        MinimumAndMaximum = Join-Path -Path $TestDrive -ChildPath 'staging-minimum-and-maximum/Fixture/Fixture.psd1'
    }

    # ONE RUN OF THE BODY. $Config overrides the happy-path defaults; $Environment overrides TAG and the key.
    function Invoke-Publish ([System.Collections.Hashtable] $Config = @{}, [System.Collections.Hashtable] $Environment = @{}) {
        $caseRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid())
        New-Item -Path $caseRoot -ItemType 'Directory' -Force | Out-Null
        $settings = @{
            Assets         = @('Fixture-v1.2.3.zip', 'Test-Results.xml')
            Immutable      = $true
            VerifyExit     = 0
            ReleaseMissing = $false
            ZipPath        = $zips['Good']
            Find           = 'missing'
            InstallFails   = @()
            PublishFails   = $false
        }
        foreach ($key in $Config.Keys) {
            $settings[$key] = $Config[$key]
        }
        $configPath = Join-Path -Path $caseRoot -ChildPath 'stub-config.json'
        $logPath = Join-Path -Path $caseRoot -ChildPath 'stub-log.jsonl'
        $settings | ConvertTo-Json -Depth 5 | Set-Content -Path $configPath -Encoding 'utf8'
        $stepEnvironment = @{
            TAG                   = 'v1.2.3'
            PSGALLERY_API_KEY     = 'test-key'
            GH_REPO               = 'owner/Fixture'
            PSRESOURCEGET_VERSION = $hostPSResourceGet
            STUB_CONFIG           = $configPath
            STUB_LOG              = $logPath
        }
        foreach ($key in $Environment.Keys) {
            $stepEnvironment[$key] = $Environment[$key]
        }
        $result = Invoke-StepBody -Body ($prelude + "`n" + $body) -WorkingDirectory $caseRoot -Environment $stepEnvironment
        $calls = if (Test-Path -LiteralPath $logPath) { @(Get-Content -Path $logPath | ForEach-Object -Process { $_ | ConvertFrom-Json }) } else { @() }
        [PSCustomObject] @{
            ExitCode = $result.ExitCode
            Output   = $result.Output
            Calls    = $calls
            Gh       = @($calls.Where({ $_.Command -eq 'gh' }) | ForEach-Object -Process { $_.Args -join ' ' })
            Installs = @($calls.Where({ $_.Command -eq 'Install-PSResource' }))
            Publish  = @($calls.Where({ $_.Command -eq 'Publish-PSResource' }))
            Finds    = @($calls.Where({ $_.Command -eq 'Find-PSResource' }))
        }
    }
}

Describe -Name 'publish-gallery.yml publish step' -Fixture {
    Context -Name 'the happy path' -Fixture {
        BeforeAll {
            $run = Invoke-Publish
        }
        It -Name 'succeeds' -Test {
            $run.ExitCode | Should -Be 0 -Because $run.Output
        }
        It -Name 'reads, downloads and verifies the tag''s release asset' -Test {
            $run.Gh[0] | Should -BeExactly 'release view v1.2.3 --json isImmutable,assets'
            $run.Gh[1] | Should -Match '^release download v1\.2\.3 --pattern Fixture-v1\.2\.3\.zip --dir .+ --clobber$'
            $run.Gh[2] | Should -Match '^release verify-asset v1\.2\.3 .+Fixture-v1\.2\.3\.zip$'
        }
        It -Name 'checks the Gallery for exactly the module and version' -Test {
            $run.Finds | Should -HaveCount 1
            $run.Finds[0].Name | Should -BeExactly 'Fixture'
            $run.Finds[0].Version | Should -BeExactly '1.2.3'
            $run.Finds[0].Repository | Should -BeExactly 'PSGallery'
        }
        It -Name 'publishes once, the expanded module folder, to PSGallery, with the key' -Test {
            $run.Publish | Should -HaveCount 1
            $run.Publish[0].Path | Should -Match '[\\/]expanded[\\/]Fixture$'
            $run.Publish[0].Repository | Should -BeExactly 'PSGallery'
            $run.Publish[0].ApiKey | Should -BeExactly 'test-key'
        }
        It -Name 'never skips the dependency check or manifest validation' -Test {
            $run.Publish[0].Bound | Should -Not -Contain 'SkipDependenciesCheck'
            $run.Publish[0].Bound | Should -Not -Contain 'SkipModuleManifestValidate'
        }
        It -Name 'installs nothing for a manifest without RequiredModules' -Test {
            $run.Installs | Should -HaveCount 0
        }
    }

    Context -Name 'the key' -Fixture {
        It -Name 'fails before any call when the key is <Description>' -ForEach @(
            @{ Description = 'empty'; Key = '' }
            @{ Description = 'whitespace'; Key = '   ' }
            @{ Description = 'unset'; Key = $null }
        ) -Test {
            $run = Invoke-Publish -Environment @{ PSGALLERY_API_KEY = $Key }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'PSGALLERY_API_KEY is empty'
            $run.Calls | Should -HaveCount 0
        }
    }

    Context -Name 'the tag' -Fixture {
        It -Name 'skips a prerelease tag with a notice, before any call' -Test {
            $run = Invoke-Publish -Environment @{ TAG = 'v1.2.3-beta1' }
            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Output | Should -Match '::notice::Tag \[v1\.2\.3-beta1\] is a prerelease'
            $run.Calls | Should -HaveCount 0
        }
        It -Name 'fails a tag that is not a three-part vX.Y.Z: <Tag>' -ForEach @(
            @{ Tag = 'v1.2' }
            @{ Tag = 'v1.2.3.4' }
            @{ Tag = 'version1' }
        ) -Test {
            $run = Invoke-Publish -Environment @{ TAG = $Tag }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match ('Tag \[{0}\] is not v<major>' -f [System.Text.RegularExpressions.Regex]::Escape($Tag))
            $run.Calls | Should -HaveCount 0
        }
    }

    Context -Name 'the GitHub release and its asset' -Fixture {
        It -Name 'fails without uploading when the tag has no GitHub release' -Test {
            $run = Invoke-Publish -Config @{ ReleaseMissing = $true }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'No GitHub release for tag \[v1\.2\.3\] in \[owner/Fixture\]'
            $run.Gh | Should -HaveCount 1
            $run.Publish | Should -HaveCount 0
        }
        It -Name 'fails and lists the assets when <Description>' -ForEach @(
            @{ Description = 'no asset matches'; Assets = @('Test-Results.xml', 'Fixture-v1.2.2.zip'); Found = 0 }
            @{ Description = 'two assets match'; Assets = @('Fixture-v1.2.3.zip', 'Other-v1.2.3.zip'); Found = 2 }
        ) -Test {
            $run = Invoke-Publish -Config @{ Assets = $Assets }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match ('found {0}\. Assets: \[{1}\]' -f $Found, [System.Text.RegularExpressions.Regex]::Escape($Assets -join ', '))
            $run.Publish | Should -HaveCount 0
        }
        It -Name 'fails when an immutable release''s asset does not match its attestation' -Test {
            $run = Invoke-Publish -Config @{ VerifyExit = 1 }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'does not match the attested asset of immutable release \[v1\.2\.3\]'
            $run.Publish | Should -HaveCount 0
        }
        It -Name 'publishes from a mutable release without verifying, and says so' -Test {
            $run = Invoke-Publish -Config @{ Immutable = $false }
            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Output | Should -Match '::notice::Release \[v1\.2\.3\] is not immutable'
            @($run.Gh | Where-Object -FilterScript { $_ -like 'release verify-asset*' }) | Should -HaveCount 0
            $run.Publish | Should -HaveCount 1
        }
    }

    Context -Name 'the manifest' -Fixture {
        It -Name 'fails and names the expected path when the zip has no manifest' -Test {
            $run = Invoke-Publish -Config @{ ZipPath = $zips['NoManifest'] }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'Expected the manifest at \[Fixture/Fixture\.psd1\] inside \[Fixture-v1\.2\.3\.zip\]'
            $run.Finds | Should -HaveCount 0
            $run.Publish | Should -HaveCount 0
        }
        It -Name 'fails and prints both versions when ModuleVersion does not match the tag' -Test {
            $run = Invoke-Publish -Config @{ ZipPath = $zips['WrongVersion'] }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'Tag \[v1\.2\.3\] does not match ModuleVersion \[1\.2\.4\]'
            $run.Finds | Should -HaveCount 0
            $run.Publish | Should -HaveCount 0
        }
        It -Name 'fails when the manifest declares Prerelease under a release tag' -Test {
            $run = Invoke-Publish -Config @{ ZipPath = $zips['Prerelease'] }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'declares Prerelease \[beta1\], so it would publish 1\.2\.3-beta1'
            $run.Publish | Should -HaveCount 0
        }
    }

    Context -Name 'a version already on the Gallery' -Fixture {
        It -Name 'skips with a notice, installing and publishing nothing' -Test {
            $run = Invoke-Publish -Config @{ Find = 'found'; ZipPath = $zips['RequiredModules'] }
            $run.ExitCode | Should -Be 0 -Because $run.Output
            $run.Output | Should -Match '::notice::Fixture 1\.2\.3 is already on the PowerShell Gallery'
            $run.Installs | Should -HaveCount 0
            $run.Publish | Should -HaveCount 0
        }
        It -Name 'fails when the Gallery lookup errors with anything but PackageNotFound' -Test {
            $run = Invoke-Publish -Config @{ Find = 'error' }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'Could not check the PowerShell Gallery for Fixture 1\.2\.3: Response status code'
            $run.Publish | Should -HaveCount 0
        }
    }

    Context -Name 'RequiredModules' -Fixture {
        BeforeAll {
            $run = Invoke-Publish -Config @{ ZipPath = $zips['RequiredModules'] }
        }
        It -Name 'installs every entry from PSGallery, then publishes' -Test {
            $run.ExitCode | Should -Be 0 -Because $run.Output
            @($run.Installs | ForEach-Object -Process { $_.Name }) | Should -Be @('Plain', 'Minimum', 'Exact')
            @($run.Installs | Where-Object -FilterScript { $_.Repository -ne 'PSGallery' }) | Should -HaveCount 0
            $run.Publish | Should -HaveCount 1
        }
        It -Name 'installs <Name> <Verdict>, as ADR-0008 resolves it' -ForEach @(
            @{ Name = 'Plain'; Version = $null; Verdict = 'at latest' }
            @{ Name = 'Minimum'; Version = $null; Verdict = 'at latest, which satisfies its minimum' }
            @{ Name = 'Exact'; Version = '2.0.0'; Verdict = 'pinned exactly, as a bare version' }
        ) -Test {
            $install = @($run.Installs | Where-Object -FilterScript { $_.Name -eq $Name })
            $install | Should -HaveCount 1
            $install[0].Version | Should -Be $Version
        }
        It -Name 'fails without installing or publishing when an entry declares MaximumVersion: <Fixture>' -ForEach @(
            @{ Fixture = 'MaximumOnly'; Module = 'Capped' }
            @{ Fixture = 'MinimumAndMaximum'; Module = 'Ranged' }
        ) -Test {
            $failed = Invoke-Publish -Config @{ ZipPath = $zips[$Fixture] }
            $failed.ExitCode | Should -Be 1
            $failed.Output | Should -Match ('RequiredModules entry \[{0}\] declares MaximumVersion, which the harness does not resolve' -f $Module)
            $failed.Installs | Should -HaveCount 0
            $failed.Publish | Should -HaveCount 0
        }
        It -Name 'fails without publishing when an entry cannot be installed' -Test {
            $failed = Invoke-Publish -Config @{ ZipPath = $zips['RequiredModules']; InstallFails = @('Exact') }
            $failed.ExitCode | Should -Be 1
            $failed.Output | Should -Match 'Could not install RequiredModules entry \[Exact\] 2\.0\.0: No match was found for Exact'
            $failed.Publish | Should -HaveCount 0
        }
    }

    # THE STEP MIRRORS THE HARNESS'S RESOLUTION RATHER THAN CALLING IT (NO HARNESS CHECKOUT, AC 4),
    # SO THE TWO COPIES OF THE ADR-0008 RULE ARE HELD TOGETHER HERE: CHANGE ONE AND THIS GOES RED.
    Context -Name 'agreement with the harness''s Get-HarnessDependency' -Fixture {
        BeforeAll {
            . (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'Build' -AdditionalChildPath 'Harness.Functions.ps1')
            $dependPath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'Build' -AdditionalChildPath 'depend.psd1'
        }
        It -Name 'installs the same names at the same versions the harness resolves' -Test {
            $harness = @(Get-HarnessDependency -DependPath $dependPath -ManifestPath $stagedManifest['RequiredModules'] | Where-Object -FilterScript { $_.Source -eq 'Manifest' })
            $step = Invoke-Publish -Config @{ ZipPath = $zips['RequiredModules'] }
            $harness | Should -Not -BeNullOrEmpty
            @($step.Installs | ForEach-Object -Process { '{0}={1}' -f $_.Name, $_.Version }) | Should -Be @($harness | ForEach-Object -Process { '{0}={1}' -f $_.Name, $_.Version })
        }
        It -Name 'refuses a MaximumVersion entry, as the harness does: <Fixture>' -ForEach @(
            @{ Fixture = 'MaximumOnly' }
            @{ Fixture = 'MinimumAndMaximum' }
        ) -Test {
            { Get-HarnessDependency -DependPath $dependPath -ManifestPath $stagedManifest[$Fixture] } | Should -Throw -ExpectedMessage '*declares MaximumVersion*'
            (Invoke-Publish -Config @{ ZipPath = $zips[$Fixture] }).ExitCode | Should -Be 1
        }
    }

    Context -Name 'the upload' -Fixture {
        It -Name 'fails with the tool''s message when Publish-PSResource rejects the package' -Test {
            $run = Invoke-Publish -Config @{ PublishFails = $true }
            $run.ExitCode | Should -Be 1
            $run.Output | Should -Match 'Publish-PSResource rejected Fixture 1\.2\.3: The package version already exists'
            $run.Publish | Should -HaveCount 1
        }
    }
}
