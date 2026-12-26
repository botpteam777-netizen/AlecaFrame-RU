$ErrorActionPreference = "Stop"

$installDir = Join-Path $env:LOCALAPPDATA "AlecaFrame-RU"
$appId = "afmcagbpgggkpdkokjhjkllpegnadmkignlonpjm"
$extensionsRoot = Join-Path $env:LOCALAPPDATA "Overwolf\Extensions\$appId"

function Show-Message {
    param([string]$Text, [string]$Title, [string]$Icon = "Information")
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.MessageBox]::Show(
        $Text, $Title,
        [Windows.Forms.MessageBoxButtons]::OK,
        [Windows.Forms.MessageBoxIcon]::$Icon
    ) | Out-Null
}

try {
    $source = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd("\")
    $target = [IO.Path]::GetFullPath($installDir).TrimEnd("\")

    if ($source -ne $target) {
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        foreach ($item in @("Install-AlecaFrame-RU.ps1", "Start-AlecaFrame-RU.ps1", "Uninstall-AlecaFrame-RU.ps1",
                            "Start-AlecaFrame-RU.vbs", "Start-AlecaFrame-RU.cmd", "Uninstall-AlecaFrame-RU.cmd", "Установить.cmd", "icon-ru.ico", "icon-uninstall.ico")) {
            $from = Join-Path $source $item
            if (Test-Path -LiteralPath $from) { Copy-Item -LiteralPath $from -Destination (Join-Path $target $item) -Force }
        }
        $assetsTarget = Join-Path $target "assets"
        New-Item -ItemType Directory -Path $assetsTarget -Force | Out-Null
        foreach ($asset in @("alecaframe-ru.js", "alecaframe-ru-items.js")) {
            Copy-Item -LiteralPath (Join-Path $source "assets\$asset") -Destination (Join-Path $assetsTarget $asset) -Force
        }
    }

    $shell = New-Object -ComObject WScript.Shell
    $desktop = [Environment]::GetFolderPath("Desktop")

    $startShortcut = $shell.CreateShortcut((Join-Path $desktop "AlecaFrame RU.lnk"))
    $startShortcut.TargetPath = "wscript.exe"
    $startShortcut.Arguments = '"' + (Join-Path $target "Start-AlecaFrame-RU.vbs") + '"'
    $startShortcut.WorkingDirectory = $target
    $startShortcut.Description = "Запуск AlecaFrame с русским интерфейсом"
    $startShortcut.IconLocation = (Join-Path $target "icon-ru.ico") + ",0"
    $startShortcut.Save()

    $uninstallShortcut = $shell.CreateShortcut((Join-Path $desktop "Удалить AlecaFrame RU.lnk"))
    $uninstallShortcut.TargetPath = Join-Path $target "Uninstall-AlecaFrame-RU.cmd"
    $uninstallShortcut.WorkingDirectory = $target
    $uninstallShortcut.Description = "Удалить русификацию AlecaFrame"
    $uninstallShortcut.IconLocation = (Join-Path $target "icon-uninstall.ico") + ",0"
    $uninstallShortcut.Save()

    $note = "Готово! Русификатор установлен в:`n$target`n`nНа рабочем столе появились ярлыки «AlecaFrame RU» (запуск) и «Удалить AlecaFrame RU» (полное удаление)."
    $hasVersion = @(Get-ChildItem -LiteralPath $extensionsRoot -Directory -ErrorAction SilentlyContinue).Count -gt 0
    if (-not $hasVersion) {
        $note += "`n`nВнимание: AlecaFrame в Overwolf пока не найден. Установите AlecaFrame через Overwolf и запустите «AlecaFrame RU»."
    }
    Show-Message -Text $note -Title "AlecaFrame RU: установка"
}
catch {
    Show-Message -Text ("Не удалось установить русификатор:`n" + $_.Exception.Message) -Title "AlecaFrame RU: ошибка установки" -Icon "Error"
    exit 1
}
