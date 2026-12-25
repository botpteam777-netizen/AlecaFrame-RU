$ErrorActionPreference = "Stop"

$appId = "afmcagbpgggkpdkokjhjkllpegnadmkignlonpjm"
$extensionsRoot = Join-Path $env:LOCALAPPDATA "Overwolf\Extensions\$appId"
$packagesRoot = Join-Path $env:LOCALAPPDATA "Overwolf\PackagesCache\$appId"
$stateRoot = Join-Path $env:LOCALAPPDATA "AlecaFrame-RU-Patch"
$installDir = Join-Path $env:LOCALAPPDATA "AlecaFrame-RU"
$injectedScripts = @("alecaframe-ru.js", "alecaframe-ru-items.js")
# Страницы, в которые лаунчер вставляет <script> русификации.
$targetPages = @(
    "background.html", "main.html", "AFBuilds.html", "InGameNotification.html",
    "relicOverlay.html", "relicRecommendation.html", "rivenOverlay.html",
    "SquadMakingMain.html", "SquadMakingSquad.html", "tradeFinishedNotification.html"
)
$scriptTag = '<script src="assets/js/alecaframe-ru.js"></script>'

function Show-Message {
    param([string]$Text, [string]$Title, [string]$Icon = "Information")
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.MessageBox]::Show(
        $Text, $Title,
        [Windows.Forms.MessageBoxButtons]::OK,
        [Windows.Forms.MessageBoxIcon]::$Icon
    ) | Out-Null
}

function Restore-Version {
    param([string]$Version, [string]$VersionPath)
    $entries = @("_metadata/verified_contents.json")
    $entries += $targetPages | ForEach-Object { "web/$_" }
    $opk = Join-Path $packagesRoot "$Version\app.opk"
    $backupRoot = Join-Path $stateRoot "OfficialBackup\$Version"

    if (Test-Path -LiteralPath $opk) {
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($opk)
        try {
            foreach ($entryName in $entries) {
                $entry = $archive.GetEntry($entryName)
                if (-not $entry) { continue }
                $target = Join-Path $VersionPath ($entryName.Replace("/", "\"))
                New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                $inStream = $entry.Open()
                $outStream = [IO.File]::Create($target)
                try { $inStream.CopyTo($outStream) } finally { $outStream.Dispose(); $inStream.Dispose() }
            }
        }
        finally { $archive.Dispose() }
    }
    else {
        foreach ($entryName in $entries) {
            $backup = Join-Path $backupRoot ($entryName.Replace("/", "\"))
            if (-not (Test-Path -LiteralPath $backup)) { continue }
            $target = Join-Path $VersionPath ($entryName.Replace("/", "\"))
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            Copy-Item -LiteralPath $backup -Destination $target -Force
        }
    }

    foreach ($scriptName in $injectedScripts) {
        $file = Join-Path $VersionPath "web\assets\js\$scriptName"
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    }
}

try {
    if (Test-Path -LiteralPath $extensionsRoot) {
        foreach ($dir in (Get-ChildItem -LiteralPath $extensionsRoot -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "manifest.json") })) {
            Restore-Version -Version $dir.Name -VersionPath $dir.FullName
        }
    }

    if (Test-Path -LiteralPath $stateRoot) {
        Remove-Item -LiteralPath $stateRoot -Recurse -Force
    }

    $desktop = [Environment]::GetFolderPath("Desktop")
    foreach ($lnk in @((Join-Path $desktop "AlecaFrame RU.lnk"), (Join-Path $desktop "Удалить AlecaFrame RU.lnk"))) {
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force }
    }

    $source = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd("\")
    $target = [IO.Path]::GetFullPath($installDir).TrimEnd("\")
    $folderToDelete = $null
    if (Test-Path -LiteralPath $target) { $folderToDelete = $target }
    elseif ($source -ne $target) { $folderToDelete = $source }
    if ($folderToDelete) {
        # Папку с запущенным скриптом Windows удалить сразу не даёт: откладываем rmdir.
        Start-Process -FilePath "cmd.exe" -ArgumentList "/c ping -n 4 127.0.0.1 >nul & rmdir /s /q `"$folderToDelete`"" -WindowStyle Hidden
    }
    Show-Message -Text "Русификатор удалён, официальные файлы AlecaFrame восстановлены.`nAlecaFrame снова запускается в оригинальном виде через Overwolf." -Title "AlecaFrame RU: удаление"
}
catch {
    Show-Message -Text ("Не удалось полностью удалить русификатор:`n" + $_.Exception.Message + "`n`nПроверьте вручную: закройте Overwolf, переустановите AlecaFrame в Overwolf при необходимости.") -Title "AlecaFrame RU: ошибка удаления" -Icon "Error"
    exit 1
}
