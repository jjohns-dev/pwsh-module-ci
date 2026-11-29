[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Pester assigns fixtures in BeforeAll and consumes them in It blocks; PSScriptAnalyzer cannot follow that scope.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Pester passes -Data to the file and reads the parameters inside BeforeAll and It blocks.')]
param (
    [System.String] $ProjectPath,
    [System.String] $ModuleName
)

# OPT-IN: LOADED ONLY WHEN THE CONSUMER'S Build/harness.psd1 SETS GalleryReadiness = $true (#105).
# THE METADATA THE POWERSHELL GALLERY SHOWS, CHECKED ON EVERY PR RATHER THAN AT PUBLISH TIME.
BeforeAll {
    if ([System.String]::IsNullOrWhiteSpace($ProjectPath) -or [System.String]::IsNullOrWhiteSpace($ModuleName)) {
        Write-Error -Message 'ProjectPath and ModuleName must be passed with New-PesterContainer -Data.' -ErrorAction 'Stop'
    }
    $declared = Import-PowerShellDataFile -LiteralPath (Join-Path -Path $ProjectPath -ChildPath ('{0}.psd1' -f $ModuleName))
    $psData = @{}
    $privateData = $declared['PrivateData']
    if ($privateData -is [System.Collections.IDictionary] -and $privateData['PSData'] -is [System.Collections.IDictionary]) {
        $psData = $privateData['PSData']
    }
}

Describe -Name 'Shared: PowerShell Gallery readiness' -Fixture {
    It -Name 'declares at least one tag in PrivateData.PSData.Tags' -Test {
        $tags = @(@($psData['Tags']).Where({ -not [System.String]::IsNullOrWhiteSpace([System.String] $_) }))
        $tags.Count | Should -BeGreaterThan 0 -Because 'Gallery search and the package page use Tags'
    }
    It -Name 'declares a LicenseUri in PrivateData.PSData' -Test {
        [System.String]::IsNullOrWhiteSpace([System.String] $psData['LicenseUri']) | Should -BeFalse -Because 'the Gallery package page links the license from LicenseUri'
    }
}
