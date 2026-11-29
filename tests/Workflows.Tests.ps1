[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Pester assigns fixtures in BeforeDiscovery/BeforeAll and consumes them in It blocks; PSScriptAnalyzer cannot follow that scope.')]
param ()

BeforeDiscovery {
    $workflows = @(
        @{ File = 'ci.yml'; Job = 'validate' }
        @{ File = 'release.yml'; Job = 'release' }
        @{ File = 'pssa-sarif.yml'; Job = 'analyze' }
    )
    $buildCallers = @(
        @{ File = 'ci.yml'; Job = 'validate'; Tasks = @('Init', 'CombineFunctionsAndStage', 'Analyze', 'Test') }
        @{ File = 'release.yml'; Job = 'release'; Tasks = @('Init', 'CombineFunctionsAndStage', 'Analyze', 'Test', 'CreateBuildArtifact') }
    )
}

BeforeAll {
    $workflowRoot = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath '.github' -AdditionalChildPath 'workflows'
    function Get-WorkflowJob ([System.String] $File, [System.String] $Job) {
        $document = ConvertFrom-Yaml -Yaml (Get-Content -Path (Join-Path -Path $workflowRoot -ChildPath $File) -Raw)
        $document['jobs'][$Job]
    }
}

Describe -Name 'Harness checkout in <File>' -ForEach $workflows -Fixture {
    BeforeAll {
        $steps = @((Get-WorkflowJob -File $File -Job $Job)['steps'])
        $harnessSteps = @($steps.Where({ $_['with'] -and $_['with']['path'] -eq '.harness' }))
    }
    It -Name 'checks the harness out exactly once' -Test {
        $harnessSteps | Should -HaveCount 1
    }
    It -Name 'checks out the workflow''s own repository at the workflow''s own commit' -Test {
        $harnessSteps[0]['with']['repository'] | Should -BeExactly '${{ job.workflow_repository }}'
        $harnessSteps[0]['with']['ref'] | Should -BeExactly '${{ job.workflow_sha }}'
    }
    It -Name 'leaves no credentials in the harness checkout' -Test {
        $harnessSteps[0]['with']['persist-credentials'] | Should -BeFalse
    }
    It -Name 'uses the same pinned checkout action as the caller checkout' -Test {
        $harnessSteps[0]['uses'] | Should -BeExactly $steps[0]['uses']
        $harnessSteps[0]['uses'] | Should -Match '@[0-9a-f]{40}$'
    }
}

Describe -Name 'Step names in <File>' -ForEach $workflows -Fixture {
    BeforeAll {
        $document = ConvertFrom-Yaml -Yaml (Get-Content -Path (Join-Path -Path $workflowRoot -ChildPath $File) -Raw)
        $allSteps = @(foreach ($j in $document['jobs'].Values) { $j['steps'] })
    }
    It -Name 'names every step, so the Actions UI never shows the first line of a run: block (#79)' -Test {
        $allSteps.Count | Should -BeGreaterThan 0
        $allSteps.Where({ [System.String]::IsNullOrWhiteSpace($_['name']) }).ForEach({ "$($_['uses'])$($_['run'])" }) | Should -BeNullOrEmpty
    }
}

Describe -Name 'Step names shared by ci.yml and release.yml' -Fixture {
    BeforeAll {
        function Get-HarnessStepName ([System.String] $File, [System.String] $Job, [System.String] $Task) {
            @((Get-WorkflowJob -File $File -Job $Job)['steps'].Where({ "$($_['run'])" -match ('-TaskList\s+''{0}''|TaskList\s*=\s*''{0}''' -f $Task) })).ForEach({ $_['name'] })
        }
    }
    It -Name 'gives the <_> step the same name in both' -ForEach @('Init', 'CombineFunctionsAndStage', 'Analyze', 'Test') -Test {
        $ciName = @(Get-HarnessStepName -File 'ci.yml' -Job 'validate' -Task $_)
        $ciName | Should -HaveCount 1
        $ciName[0] | Should -Not -BeNullOrEmpty
        Get-HarnessStepName -File 'release.yml' -Job 'release' -Task $_ | Should -BeExactly $ciName[0]
    }
}

Describe -Name 'Harness location in <File>' -ForEach $workflows -Fixture {
    BeforeAll {
        $steps = @((Get-WorkflowJob -File $File -Job $Job)['steps'])
        $checkoutIndex = $steps.IndexOf(@($steps.Where({ $_['with'] -and $_['with']['path'] -eq '.harness' }))[0])
        $moveSteps = @($steps.Where({ "$($_['run'])" -match 'Move-Item\s+-LiteralPath\s+''\.harness''\s+-Destination\s+\(Join-Path\s+-Path\s+\$env:RUNNER_TEMP\s+-ChildPath\s+''harness''\)' }))
        $harnessUsers = @($steps.Where({ "$($_['run'])" -match 'RUNNER_TEMP/harness/' }))
    }
    It -Name 'moves the harness out of the workspace exactly once' -Test {
        $moveSteps | Should -HaveCount 1
    }
    It -Name 'moves it right after checking it out, before any step uses it' -Test {
        $steps.IndexOf($moveSteps[0]) | Should -Be ($checkoutIndex + 1)
        $harnessUsers.Count | Should -BeGreaterThan 0
        foreach ($user in $harnessUsers) {
            $steps.IndexOf($user) | Should -BeGreaterThan $steps.IndexOf($moveSteps[0])
        }
    }
    It -Name 'never runs anything from .harness/ inside the workspace' -Test {
        $steps.Where({ "$($_['run'])" -match '\.harness[\\/]' }) | Should -HaveCount 0
    }
}

Describe -Name 'Build calls in <File>' -ForEach $buildCallers -Fixture {
    BeforeAll {
        $runBodies = @((Get-WorkflowJob -File $File -Job $Job)['steps'].Where({ $_['run'] }).ForEach({ $_['run'] }))
        $harnessCalls = @($runBodies.Where({ $_ -match 'RUNNER_TEMP/harness/Build/build\.ps1' }))
    }
    It -Name 'never runs the consumer''s Build/build.ps1, which is the shim' -Test {
        $runBodies.Where({ $_ -match '(^|[\s(])\./Build/build\.ps1' }) | Should -HaveCount 0
    }
    It -Name 'passes the caller''s workspace as the project path on every harness call' -Test {
        $harnessCalls.Count | Should -BeGreaterThan 0
        $harnessCalls.Where({ $_ -notmatch 'ProjectPath\s*=?\s*\$env:GITHUB_WORKSPACE' }) | Should -HaveCount 0
    }
    It -Name 'runs every expected task through the harness' -Test {
        $joined = $harnessCalls -join "`n"
        foreach ($task in $Tasks) {
            $joined | Should -Match ('''{0}''' -f $task) -Because ('task {0} must be run' -f $task)
        }
    }
}

Describe -Name 'release.yml dry run' -Fixture {
    BeforeAll {
        $document = ConvertFrom-Yaml -Yaml (Get-Content -Path (Join-Path -Path $workflowRoot -ChildPath 'release.yml') -Raw)
        $steps = @($document['jobs']['release']['steps'])
    }
    It -Name 'declares a boolean dry-run input that defaults to false' -Test {
        $dryRun = $document['on']['workflow_call']['inputs']['dry-run']
        $dryRun['type'] | Should -BeExactly 'boolean'
        $dryRun['default'] | Should -BeFalse
    }
    It -Name 'skips only the publishing step on a dry run' -Test {
        $gated = @($steps.Where({ "$($_['if'])" -match 'inputs\.dry-run' }))
        $gated | Should -HaveCount 1
        $gated[0]['uses'] | Should -Match '^softprops/action-gh-release@'
    }
    It -Name 'still verifies the results and uploads the artifact on a dry run' -Test {
        $verify = $steps.Where({ $_['name'] -eq 'Verify Pester results' })[0]
        $upload = $steps.Where({ "$($_['uses'])" -match '^actions/upload-artifact@' })[0]
        "$($verify['if'])" | Should -Not -Match 'dry-run'
        "$($upload['if'])" | Should -Not -Match 'dry-run'
    }
}

Describe -Name 'pssa-sarif.yml' -Fixture {
    BeforeAll {
        $document = ConvertFrom-Yaml -Yaml (Get-Content -Path (Join-Path -Path $workflowRoot -ChildPath 'pssa-sarif.yml') -Raw)
        $runStep = @($document['jobs']['analyze']['steps'].Where({ $_['name'] -eq 'Run PSScriptAnalyzer' }))[0]
        $run = $runStep['run']
        $reportStep = @($document['jobs']['analyze']['steps'].Where({ $_['name'] -eq 'Report PSScriptAnalyzer findings' }))[0]
        $uploadStep = @($document['jobs']['analyze']['steps'].Where({ $_['name'] -eq 'Upload SARIF results file' }))[0]
    }
    It -Name 'takes only the upload-sarif input, and no longer a settings path' -Test {
        @($document['on']['workflow_call']['inputs'].Keys) | Should -Be @('upload-sarif')
    }
    It -Name 'defaults upload-sarif to true, as an optional boolean, so existing callers are unchanged' -Test {
        $uploadInput = $document['on']['workflow_call']['inputs']['upload-sarif']
        $uploadInput['type'] | Should -BeExactly 'boolean'
        $uploadInput['default'] | Should -BeTrue
        $uploadInput['required'] | Should -BeFalse
    }
    It -Name 'gates the ConvertToSARIF install, the conversion and the upload on upload-sarif' -Test {
        $run | Should -Match 'ConvertToSARIF'
        $runStep['if'] | Should -BeExactly '${{ inputs.upload-sarif }}'
        $uploadStep['if'] | Should -BeExactly '${{ inputs.upload-sarif }}'
    }
    It -Name 'never installs or loads ConvertToSARIF on the path that skips the upload' -Test {
        $reportStep['if'] | Should -BeExactly '${{ !inputs.upload-sarif }}'
        $reportStep['run'] | Should -Not -Match 'ConvertToSARIF|ConvertTo-SARIF'
    }
    It -Name 'reports through the shared harness analysis and the same PSScriptAnalyzer pin' -Test {
        $reportStep['run'] | Should -Match 'Invoke-HarnessAnalysis -ProjectPath \$env:GITHUB_WORKSPACE'
        $reportStep['run'] | Should -Match 'Write-HarnessAnalysisReport'
        $reportStep['run'] | Should -Match 'RUNNER_TEMP/harness/Build/depend\.psd1'
        $reportStep['run'] | Should -Not -Match 'Invoke-ScriptAnalyzer'
        $reportStep['run'] | Should -Match '(?m)^\s*\$ErrorActionPreference = ''Stop'''
        $reportStep['shell'] | Should -BeExactly 'pwsh'
    }
    It -Name 'keeps the job name and the permissions a caller must already grant' -Test {
        $job = $document['jobs']['analyze']
        $job['name'] | Should -BeExactly 'PSScriptAnalyzer'
        $job['permissions']['security-events'] | Should -BeExactly 'write'
        $job['permissions']['contents'] | Should -BeExactly 'read'
        $job['permissions'].Keys | Should -HaveCount 2
    }
    It -Name 'keeps the harness checkout and the move step ahead of both analysis paths' -Test {
        $names = @($document['jobs']['analyze']['steps'] | ForEach-Object -Process { $_['name'] })
        $names.IndexOf('Move the build harness out of the workspace') | Should -BeLessThan $names.IndexOf('Run PSScriptAnalyzer')
        $names.IndexOf('Move the build harness out of the workspace') | Should -BeLessThan $names.IndexOf('Report PSScriptAnalyzer findings')
    }
    It -Name 'analyses the caller''s workspace through the harness' -Test {
        $run | Should -Match 'Invoke-HarnessAnalysis -ProjectPath \$env:GITHUB_WORKSPACE'
        $run | Should -Not -Match 'Invoke-ScriptAnalyzer'
    }
    It -Name 'takes the PSScriptAnalyzer version from the harness pin, not a literal' -Test {
        $run | Should -Match 'RUNNER_TEMP/harness/Build/depend\.psd1'
        $run | Should -Not -Match '1\.2\d\.\d'
    }
}

Describe -Name 'publish-gallery.yml' -Fixture {
    BeforeAll {
        $document = ConvertFrom-Yaml -Yaml (Get-Content -Path (Join-Path -Path $workflowRoot -ChildPath 'publish-gallery.yml') -Raw)
        $job = $document['jobs']['publish']
        $steps = @($job['steps'])
        $publishStep = @($steps.Where({ $_['id'] -eq 'publish' }))[0]
    }
    It -Name 'is callable only as a reusable workflow' -Test {
        @($document['on'].Keys) | Should -Be @('workflow_call')
    }
    It -Name 'declares exactly one secret, the API key, by name and required' -Test {
        $secrets = $document['on']['workflow_call']['secrets']
        @($secrets.Keys) | Should -Be @('PSGALLERY_API_KEY')
        $secrets['PSGALLERY_API_KEY']['required'] | Should -BeTrue
    }
    It -Name 'takes only an optional environment input, defaulting to none' -Test {
        $inputs = $document['on']['workflow_call']['inputs']
        @($inputs.Keys) | Should -Be @('environment')
        $inputs['environment']['type'] | Should -BeExactly 'string'
        $inputs['environment']['required'] | Should -BeFalse
        $inputs['environment']['default'] | Should -BeExactly ''
        $job['environment'] | Should -BeExactly '${{ inputs.environment }}'
    }
    It -Name 'skips the job, rather than failing a step, on any ref that is not a v* tag' -Test {
        $job['if'] | Should -BeExactly "startsWith(github.ref, 'refs/tags/v')"
    }
    It -Name 'grants nothing at workflow level and only contents: read to the job' -Test {
        $document['permissions'].Keys | Should -HaveCount 0
        $job['permissions'].Keys | Should -HaveCount 1
        $job['permissions']['contents'] | Should -BeExactly 'read'
    }
    It -Name 'uses no actions, so it checks out neither the consumer nor the harness and has nothing to pin' -Test {
        @($steps.Where({ $_.ContainsKey('uses') })) | Should -HaveCount 0
    }
    It -Name 'hands the API key to the publish step only' -Test {
        $publishStep['env']['PSGALLERY_API_KEY'] | Should -BeExactly '${{ secrets.PSGALLERY_API_KEY }}'
        $others = @($steps.Where({ $_['id'] -ne 'publish' }))
        foreach ($step in $others) {
            ($step | ConvertTo-Json -Depth 10) | Should -Not -Match 'PSGALLERY_API_KEY'
        }
        "$($job['env'])$($document['env'] | ConvertTo-Json -Depth 5)" | Should -Not -Match 'PSGALLERY_API_KEY'
    }
    It -Name 'pins PSResourceGet to a three-part version and installs exactly that' -Test {
        $document['env']['PSRESOURCEGET_VERSION'] | Should -Match '^\d+\.\d+\.\d+$'
        $install = @($steps.Where({ $_['name'] -eq 'Install PSResourceGet' }))[0]
        $install['run'] | Should -Match 'Microsoft\.PowerShell\.PSResourceGet'
        $install['run'] | Should -Match '\$env:PSRESOURCEGET_VERSION'
    }
    It -Name 'names every step and runs each under pwsh with ErrorActionPreference Stop' -Test {
        foreach ($step in $steps) {
            $step['name'] | Should -Not -BeNullOrEmpty
            $step['shell'] | Should -BeExactly 'pwsh'
            $step['run'] | Should -Match '^\$ErrorActionPreference = ''Stop'''
        }
    }
    It -Name 'bounds the job with a timeout' -Test {
        $job['timeout-minutes'] | Should -BeGreaterThan 0
    }
}
