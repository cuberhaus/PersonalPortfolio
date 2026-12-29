[CmdletBinding()]
param(
    [string]$PortfolioRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path,
    [string]$CvRoot = $(
        $nested = Join-Path $PSScriptRoot '..\..\..\..\..\personal\cv'
        if (Test-Path -LiteralPath $nested) { (Resolve-Path -LiteralPath $nested).Path }
        else { (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..\..\..\cv')).Path }
    )
)

$ErrorActionPreference = 'Stop'

$certificationsPath = Join-Path $PortfolioRoot 'src\data\certifications.json'
$certifications = @(Get-Content -Raw $certificationsPath | ConvertFrom-Json)
$expectedCount = $certifications.Count
$expectedKeys = @($certifications | ForEach-Object { $_.id })

if ($expectedKeys.Count -ne @($expectedKeys | Select-Object -Unique).Count) {
    throw 'Duplicate portfolio certification IDs.'
}

$duplicateDisplayOrders = $certifications |
    Group-Object displayOrder |
    Where-Object Count -gt 1
if ($duplicateDisplayOrders) {
    throw "Duplicate portfolio certification display orders: $($duplicateDisplayOrders.Name -join ', ')"
}

$duplicateNames = $certifications |
    Group-Object { $_.name.Trim().ToLowerInvariant() } |
    Where-Object Count -gt 1
if ($duplicateNames) {
    throw "Duplicate portfolio certification names: $($duplicateNames.Name -join ', ')"
}

foreach ($locale in @('en', 'es', 'ca')) {
    $localePath = Join-Path $PortfolioRoot "locales\$locale\certifications.json"
    $localized = Get-Content -Raw $localePath | ConvertFrom-Json
    $actualKeys = @($localized.PSObject.Properties.Name)

    if ($actualKeys.Count -ne $expectedCount) {
        throw "$localePath has $($actualKeys.Count) entries; expected $expectedCount."
    }
    if (Compare-Object $expectedKeys $actualKeys) {
        throw "$localePath keys must exactly match the certification IDs in src/data/certifications.json."
    }
}

$cvFiles = @(
    'cv\certifications.tex',
    'cv\certifications_es.tex',
    'cv\certifications_ca.tex'
)

foreach ($relativePath in $cvFiles) {
    $cvPath = Join-Path $CvRoot $relativePath
    $matches = Select-String -Path $cvPath -Pattern '^\s*\\cvhonor\{([^}]*)\}'
    $titles = @($matches | ForEach-Object { $_.Matches[0].Groups[1].Value })

    if ($titles.Count -ne $expectedCount) {
        throw "$cvPath has $($titles.Count) certifications; expected $expectedCount."
    }

    $duplicateTitles = $titles |
        Group-Object { $_.Trim().ToLowerInvariant() } |
        Where-Object Count -gt 1
    if ($duplicateTitles) {
        throw "Duplicate CV certification titles in ${cvPath}: $($duplicateTitles.Name -join ', ')"
    }
}

Write-Output "Certification parity passed: $expectedCount portfolio records and $expectedCount entries in each locale and CV section."