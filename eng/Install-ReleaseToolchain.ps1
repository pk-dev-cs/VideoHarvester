param(
    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory,
    [switch]$SkipIfCurrent
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$manifestPath = Join-Path $PSScriptRoot 'toolchain.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$outputPath = [IO.Path]::GetFullPath($OutputDirectory)
$toolsPath = Join-Path $outputPath 'tools'
$licensesPath = Join-Path $toolsPath 'licenses'
$installedManifestPath = Join-Path $toolsPath 'toolchain.json'
$installedManifest = $null
if ($SkipIfCurrent -and (Test-Path -LiteralPath $installedManifestPath)) {
    $installedManifest = Get-Content -LiteralPath $installedManifestPath -Raw | ConvertFrom-Json
    $missingTools = @('yt-dlp.exe', 'node.exe', 'ffmpeg.exe', 'ffprobe.exe') | Where-Object {
        -not (Test-Path -LiteralPath (Join-Path $toolsPath $_))
    }
    if (-not $missingTools -and ((Get-Content -LiteralPath $installedManifestPath -Raw) -eq (Get-Content -LiteralPath $manifestPath -Raw))) {
        return
    }
}
$temporaryPath = Join-Path ([IO.Path]::GetTempPath()) ("VideoHarvester-toolchain-" + [Guid]::NewGuid().ToString('N'))

function Test-CurrentTool {
    param([string]$Name, [string[]]$Files)

    if ($null -eq $installedManifest -or $null -eq $installedManifest.$Name) {
        return $false
    }
    foreach ($file in $Files) {
        if (-not (Test-Path -LiteralPath (Join-Path $toolsPath $file))) {
            return $false
        }
    }
    return (($installedManifest.$Name | ConvertTo-Json -Compress) -eq ($manifest.$Name | ConvertTo-Json -Compress))
}

function Get-VerifiedFile {
    param(
        [Parameter(Mandatory = $true)] [string]$Url,
        [Parameter(Mandatory = $true)] [string]$Sha256,
        [Parameter(Mandatory = $true)] [string]$Destination
    )

    Write-Host "Downloading $Url"
    try {
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing
    }
    catch {
        throw "Download failed for ${Url}: $($_.Exception.Message)"
    }
    $stream = [IO.File]::OpenRead($Destination)
    try {
        $sha256Algorithm = [Security.Cryptography.SHA256]::Create()
        try {
            $actualHash = [BitConverter]::ToString($sha256Algorithm.ComputeHash($stream)).Replace('-', '')
        }
        finally {
            $sha256Algorithm.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }

    if ($actualHash -ne $Sha256.ToUpperInvariant()) {
        throw "Checksum verification failed for $Url. Expected $Sha256, received $actualHash."
    }
}

try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Path $temporaryPath, $toolsPath, $licensesPath -Force | Out-Null

    if (-not (Test-CurrentTool 'ytDlp' @('yt-dlp.exe', 'licenses/yt-dlp-LICENSE.txt', 'licenses/yt-dlp-THIRD_PARTY_LICENSES.txt'))) {
        $ytDlpPath = Join-Path $toolsPath 'yt-dlp.exe'
        Get-VerifiedFile -Url $manifest.ytDlp.url -Sha256 $manifest.ytDlp.sha256 -Destination $ytDlpPath
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/yt-dlp/yt-dlp/$($manifest.ytDlp.version)/LICENSE" -OutFile (Join-Path $licensesPath 'yt-dlp-LICENSE.txt')
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/yt-dlp/yt-dlp/$($manifest.ytDlp.version)/THIRD_PARTY_LICENSES.txt" -OutFile (Join-Path $licensesPath 'yt-dlp-THIRD_PARTY_LICENSES.txt')
    }

    if (-not (Test-CurrentTool 'node' @('node.exe', 'licenses/node-LICENSE.txt'))) {
        $nodeArchive = Join-Path $temporaryPath 'node.zip'
        $nodeExtracted = Join-Path $temporaryPath 'node'
        Get-VerifiedFile -Url $manifest.node.url -Sha256 $manifest.node.sha256 -Destination $nodeArchive
        [IO.Compression.ZipFile]::ExtractToDirectory($nodeArchive, $nodeExtracted)
        $nodeExecutable = Get-ChildItem -Path $nodeExtracted -Filter 'node.exe' -Recurse | Select-Object -First 1
        $nodeLicense = Get-ChildItem -Path $nodeExtracted -Filter 'LICENSE' -Recurse | Select-Object -First 1
        if ($null -eq $nodeExecutable -or $null -eq $nodeLicense) {
            throw 'The Node.js archive does not contain the expected executable and license.'
        }
        Copy-Item -LiteralPath $nodeExecutable.FullName -Destination (Join-Path $toolsPath 'node.exe')
        Copy-Item -LiteralPath $nodeLicense.FullName -Destination (Join-Path $licensesPath 'node-LICENSE.txt')
    }

    if (-not (Test-CurrentTool 'ffmpeg' @('ffmpeg.exe', 'ffprobe.exe'))) {
        $ffmpegArchive = Join-Path $temporaryPath 'ffmpeg.zip'
        $ffmpegExtracted = Join-Path $temporaryPath 'ffmpeg'
        Get-VerifiedFile -Url $manifest.ffmpeg.url -Sha256 $manifest.ffmpeg.sha256 -Destination $ffmpegArchive
        [IO.Compression.ZipFile]::ExtractToDirectory($ffmpegArchive, $ffmpegExtracted)
        foreach ($fileName in 'ffmpeg.exe', 'ffprobe.exe') {
            $executable = Get-ChildItem -Path $ffmpegExtracted -Filter $fileName -Recurse | Select-Object -First 1
            if ($null -eq $executable) {
                throw "The FFmpeg archive does not contain $fileName."
            }
            Copy-Item -LiteralPath $executable.FullName -Destination (Join-Path $toolsPath $fileName)
        }

        $ffmpegLicenseFiles = Get-ChildItem -Path $ffmpegExtracted -Filter 'LICENSE*' -File -Recurse
        foreach ($licenseFile in $ffmpegLicenseFiles) {
            Copy-Item -LiteralPath $licenseFile.FullName -Destination (Join-Path $licensesPath ("ffmpeg-" + $licenseFile.Name))
        }
    }

    Copy-Item -LiteralPath $manifestPath -Destination (Join-Path $toolsPath 'toolchain.json')
}
finally {
    if (Test-Path -LiteralPath $temporaryPath) {
        Remove-Item -LiteralPath $temporaryPath -Recurse -Force
    }
}
