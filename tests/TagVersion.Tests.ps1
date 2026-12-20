[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Pester assigns fixtures in BeforeDiscovery/BeforeAll and consumes them in It blocks; PSScriptAnalyzer cannot follow that scope.')]
param ()

# Runs release.yml's 'Check the tag matches the module version' body against a staged
# manifest in TestDrive:. Every case sets GITHUB_REF_TYPE and GITHUB_REF_NAME itself:
# self-test.yml runs on a real runner, where both are already set to this repo's branch.

BeforeDiscovery {
    $cases = @(
        @{ Description = 'a tag equal to ModuleVersion'; RefType = 'tag'; RefName = 'v1.2.3'; Version = '1.2.3'; Prerelease = $null; Fails = $false; Pattern = 'matches' }
        @{ Description = 'a prerelease tag equal to ModuleVersion and Prerelease'; RefType = 'tag'; RefName = 'v1.2.3-beta1'; Version = '1.2.3'; Prerelease = 'beta1'; Fails = $false; Pattern = 'matches' }
        @{ Description = 'a four-part ModuleVersion and its tag'; RefType = 'tag'; RefName = 'v1.2.3.4'; Version = '1.2.3.4'; Prerelease = $null; Fails = $false; Pattern = 'matches' }
        @{ Description = 'a pull request ref, whatever the manifest says'; RefType = 'branch'; RefName = '12/merge'; Version = '9.9.9'; Prerelease = $null; Fails = $false; Pattern = 'does not apply' }
        @{ Description = 'a tag ahead of ModuleVersion'; RefType = 'tag'; RefName = 'v1.2.4'; Version = '1.2.3'; Prerelease = $null; Fails = $true; Pattern = 'does not match' }
        @{ Description = 'a tag behind ModuleVersion'; RefType = 'tag'; RefName = 'v1.2.2'; Version = '1.2.3'; Prerelease = $null; Fails = $true; Pattern = 'does not match' }
        @{ Description = 'a prerelease tag on a manifest without Prerelease'; RefType = 'tag'; RefName = 'v1.2.3-beta1'; Version = '1.2.3'; Prerelease = $null; Fails = $true; Pattern = 'does not match' }
        @{ Description = 'a release tag on a manifest that declares Prerelease'; RefType = 'tag'; RefName = 'v1.2.3'; Version = '1.2.3'; Prerelease = 'beta1'; Fails = $true; Pattern = 'does not match' }
        @{ Description = 'a prerelease tag naming a different Prerelease'; RefType = 'tag'; RefName = 'v1.2.3-beta2'; Version = '1.2.3'; Prerelease = 'beta1'; Fails = $true; Pattern = 'does not match' }
        @{ Description = 'a tag without the v prefix'; RefType = 'tag'; RefName = '1.2.3'; Version = '1.2.3'; Prerelease = $null; Fails = $true; Pattern = 'does not match' }
    )
}

Describe -Name 'release.yml tag-version check' -Fixture {
    BeforeAll {
        . (Join-Path -Path $PSScriptRoot -ChildPath 'WorkflowStep.Helpers.ps1')
        $releasePath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath '.github/workflows/release.yml'
        $body = Get-WorkflowStepBody -Path $releasePath -Id 'tag-version'

        function New-StagedModule {
            param (
                [System.String] $Root,
                [System.String] $Version,
                [System.String] $Prerelease
            )
            $moduleDir = Join-Path -Path $Root -ChildPath 'Staging' -AdditionalChildPath 'Fixture'
            New-Item -Path $moduleDir -ItemType 'Directory' -Force | Out-Null
            $psData = if ($Prerelease) { ('        PSData = @{{ Prerelease = ''{0}'' }}' -f $Prerelease) } else { '        PSData = @{ }' }
            $manifest = @(
                '@{'
                ('    ModuleVersion = ''{0}''' -f $Version)
                '    RootModule    = ''Fixture.psm1'''
                '    PrivateData   = @{'
                $psData
                '    }'
                '}'
            ) -join [System.Environment]::NewLine
            Set-Content -Path (Join-Path -Path $moduleDir -ChildPath 'Fixture.psd1') -Value $manifest -Encoding 'utf8'
        }
    }

    It -Name '<Description>: fails = <Fails>' -ForEach $cases -Test {
        $caseRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid())
        New-Item -Path $caseRoot -ItemType 'Directory' -Force | Out-Null
        New-StagedModule -Root $caseRoot -Version $Version -Prerelease $Prerelease
        $stepParams = @{
            Body             = $body
            WorkingDirectory = $caseRoot
            Environment      = @{ GITHUB_REF_TYPE = $RefType; GITHUB_REF_NAME = $RefName }
        }
        $result = Invoke-StepBody @stepParams
        $result.Failed | Should -Be $Fails -Because $result.Output
        $result.Output | Should -Match $Pattern
    }

    It -Name 'fails on a tag when nothing was staged' -Test {
        $caseRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid())
        New-Item -Path (Join-Path -Path $caseRoot -ChildPath 'Staging') -ItemType 'Directory' -Force | Out-Null
        $result = Invoke-StepBody -Body $body -WorkingDirectory $caseRoot -Environment @{ GITHUB_REF_TYPE = 'tag'; GITHUB_REF_NAME = 'v1.2.3' }
        $result.Failed | Should -BeTrue -Because $result.Output
        $result.Output | Should -Match 'exactly one module folder'
    }

    It -Name 'fails on a tag when the staged folder has no manifest of its name' -Test {
        $caseRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid())
        New-Item -Path (Join-Path -Path $caseRoot -ChildPath 'Staging' -AdditionalChildPath 'Fixture') -ItemType 'Directory' -Force | Out-Null
        $result = Invoke-StepBody -Body $body -WorkingDirectory $caseRoot -Environment @{ GITHUB_REF_TYPE = 'tag'; GITHUB_REF_NAME = 'v1.2.3' }
        $result.Failed | Should -BeTrue -Because $result.Output
        $result.Output | Should -Match 'staged manifest'
    }
}

Describe -Name 'release.yml tag-version check placement' -Fixture {
    BeforeAll {
        $releasePath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath '.github/workflows/release.yml'
        $steps = @((ConvertFrom-Yaml -Yaml (Get-Content -Path $releasePath -Raw))['jobs']['release']['steps'])
        $names = @($steps | ForEach-Object -Process { "$($_['name'])" })
    }
    It -Name 'runs unconditionally, so a dry run on a tag is checked too' -Test {
        $step = $steps.Where({ $_['id'] -eq 'tag-version' })[0]
        $step.Contains('if') | Should -BeFalse
    }
    It -Name 'runs after staging and before analysis' -Test {
        $index = $names.IndexOf('Check the tag matches the module version')
        $index | Should -BeGreaterThan $names.IndexOf('Stage the module')
        $index | Should -BeLessThan $names.IndexOf('Run PSScriptAnalyzer')
    }
}
