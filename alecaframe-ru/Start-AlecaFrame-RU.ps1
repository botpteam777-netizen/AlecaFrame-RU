$ErrorActionPreference = "Stop"

# Скрываем консольное окно (при запуске через .vbs окно не появляется вовсе).
Add-Type -Name Win32 -Namespace Native -MemberDefinition @"
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
"@
try { [Native.Win32]::ShowWindow([System.Console]::GetConsoleWindow(), 0) | Out-Null } catch {}

$appId = "afmcagbpgggkpdkokjhjkllpegnadmkignlonpjm"
$overwolfExe = $null
$launcherExe = $null
$extensionsRoot = Join-Path $env:LOCALAPPDATA "Overwolf\Extensions\$appId"
$packagesRoot = Join-Path $env:LOCALAPPDATA "Overwolf\PackagesCache\$appId"
$stateRoot = Join-Path $env:LOCALAPPDATA "AlecaFrame-RU-Patch"
$localizerSource = Join-Path $PSScriptRoot "assets\alecaframe-ru.js"
$itemTranslationsSource = Join-Path $PSScriptRoot "assets\alecaframe-ru-items.js"
$loadedMarker = "[AlecaFrame-RU] loaded"
$injectedScripts = @("alecaframe-ru.js", "alecaframe-ru-items.js")
$targetPages = @(
    "background.html",
    "main.html",
    "AFBuilds.html",
    "InGameNotification.html",
    "relicOverlay.html",
    "relicRecommendation.html",
    "rivenOverlay.html",
    "SquadMakingMain.html",
    "SquadMakingSquad.html",
    "tradeFinishedNotification.html"
)
$scriptTag = '<script src="assets/js/alecaframe-ru.js"></script>'
$itemTranslationsScriptTag = '<script src="assets/js/alecaframe-ru-items.js"></script>'

function Write-LauncherLog {
    param([string]$Message)
    New-Item -ItemType Directory -Path $stateRoot -Force | Out-Null
    $line = "$(Get-Date -Format o) $Message"
    Add-Content -LiteralPath (Join-Path $stateRoot "launcher.log") -Value $line -Encoding UTF8
}

function Find-OverwolfInstall {
    $candidateDirectories = New-Object System.Collections.Generic.List[string]

    $running = Get-Process -Name "Overwolf" -ErrorAction SilentlyContinue |
        Where-Object { $_.Path } |
        Select-Object -First 1
    if ($running) {
        $candidateDirectories.Add((Split-Path -Parent $running.Path))
    }

    $uninstallRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall",
        "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
    )
    foreach ($root in $uninstallRoots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue } |
            Where-Object { $_.DisplayName -eq "Overwolf" -and $_.InstallLocation } |
            ForEach-Object { $candidateDirectories.Add($_.InstallLocation.TrimEnd("\")) }
    }

    $candidateDirectories.Add((Join-Path $env:LOCALAPPDATA "Overwolf"))
    if (${env:ProgramFiles(x86)}) { $candidateDirectories.Add((Join-Path ${env:ProgramFiles(x86)} "Overwolf")) }
    if ($env:ProgramFiles) { $candidateDirectories.Add((Join-Path $env:ProgramFiles "Overwolf")) }

    foreach ($directory in $candidateDirectories | Select-Object -Unique) {
        $overwolf = Join-Path $directory "Overwolf.exe"
        $launcher = Join-Path $directory "OverwolfLauncher.exe"
        if ((Test-Path -LiteralPath $overwolf) -and (Test-Path -LiteralPath $launcher)) {
            return [pscustomobject]@{ Overwolf = $overwolf; Launcher = $launcher }
        }
    }
    throw "Не найдена папка установки Overwolf. Установите или восстановите Overwolf."
}

function Get-LatestVersionDirectory {
    $directory = Get-ChildItem -LiteralPath $extensionsRoot -Directory |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "manifest.json") } |
        Sort-Object { [version]$_.Name } -Descending |
        Select-Object -First 1
    if (-not $directory) {
        throw "Не найдена установленная версия AlecaFrame."
    }
    return $directory
}

function Assert-AppPath {
    param([string]$Path)
    $resolvedRoot = [IO.Path]::GetFullPath($extensionsRoot).TrimEnd("\") + "\"
    $resolvedPath = [IO.Path]::GetFullPath($Path)
    if (-not $resolvedPath.StartsWith($resolvedRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Проверка безопасности не пройдена: путь не принадлежит расширению AlecaFrame."
    }
}

function Get-PatchedEntries {
    $entries = @("_metadata/verified_contents.json")
    $entries += $targetPages | ForEach-Object { "web/$_" }
    return $entries
}

function Restore-OfficialFiles {
    param([string]$Version, [string]$VersionPath)
    Assert-AppPath $VersionPath
    $opk = Join-Path $packagesRoot "$Version\app.opk"
    $backupRoot = Join-Path $stateRoot "OfficialBackup\$Version"
    $entries = Get-PatchedEntries

    # Страницы, которых нет в этой версии AlecaFrame, не учитываем.
    $existingEntries = @($entries | Where-Object {
        Test-Path -LiteralPath (Join-Path $VersionPath ($_.Replace("/", "\")))
    })
    $backupComplete = $true
    foreach ($entryName in $existingEntries) {
        if (-not (Test-Path -LiteralPath (Join-Path $backupRoot ($entryName.Replace("/", "\"))))) {
            $backupComplete = $false
            break
        }
    }

    if (Test-Path -LiteralPath $opk) {
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($opk)
        try {
            foreach ($entryName in $entries) {
                $entry = $archive.GetEntry($entryName)
                if (-not $entry) {
                    Write-LauncherLog "В OPK нет $entryName — пропускаем"
                    continue
                }
                $target = Join-Path $VersionPath ($entryName.Replace("/", "\"))
                New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                $inStream = $entry.Open()
                $outStream = [IO.File]::Create($target)
                try { $inStream.CopyTo($outStream) } finally { $outStream.Dispose(); $inStream.Dispose() }
            }
        }
        finally { $archive.Dispose() }

        foreach ($entryName in $entries) {
            $source = Join-Path $VersionPath ($entryName.Replace("/", "\"))
            if (-not (Test-Path -LiteralPath $source)) { continue }
            $backup = Join-Path $backupRoot ($entryName.Replace("/", "\"))
            New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
            Copy-Item -LiteralPath $source -Destination $backup -Force
        }
        Write-LauncherLog "Официальные файлы восстановлены из OPK и сохранены в резервную копию"
    }
    elseif ($backupComplete) {
        foreach ($entryName in $existingEntries) {
            $source = Join-Path $backupRoot ($entryName.Replace("/", "\"))
            $target = Join-Path $VersionPath ($entryName.Replace("/", "\"))
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            Copy-Item -LiteralPath $source -Destination $target -Force
        }
        Write-LauncherLog "OPK недоступен; файлы восстановлены из локальной резервной копии"
    }
    else {
        $extraLocalizer = Join-Path $VersionPath "web\assets\js\alecaframe-ru.js"
        if (Test-Path -LiteralPath $extraLocalizer) {
            throw "Нет ни кэша официального OPK, ни локальной копии. Переустановите AlecaFrame в Overwolf и запустите снова."
        }
        foreach ($entryName in $existingEntries) {
            $source = Join-Path $VersionPath ($entryName.Replace("/", "\"))
            if ($entryName -like "web/*") {
                $content = [IO.File]::ReadAllText($source, [Text.Encoding]::UTF8)
                if ($content.Contains($scriptTag)) {
                    throw "Найдены старые файлы русификации, но резервной копии нет. Переустановите AlecaFrame."
                }
            }
            $backup = Join-Path $backupRoot ($entryName.Replace("/", "\"))
            New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
            Copy-Item -LiteralPath $source -Destination $backup -Force
        }
        Write-LauncherLog "OPK недоступен; создана локальная резервная копия официальных файлов"
    }

    foreach ($scriptName in $injectedScripts) {
        $extraLocalizer = Join-Path $VersionPath "web\assets\js\$scriptName"
        if (Test-Path -LiteralPath $extraLocalizer) {
            Remove-Item -LiteralPath $extraLocalizer -Force
        }
    }
}

function Add-RussianFiles {
    param([string]$VersionPath)
    Assert-AppPath $VersionPath
    $webRoot = Join-Path $VersionPath "web"
    $jsRoot = Join-Path $webRoot "assets\js"
    New-Item -ItemType Directory -Path $jsRoot -Force | Out-Null
    Copy-Item -LiteralPath $localizerSource -Destination (Join-Path $jsRoot "alecaframe-ru.js") -Force
    Copy-Item -LiteralPath $itemTranslationsSource -Destination (Join-Path $jsRoot "alecaframe-ru-items.js") -Force

    foreach ($relativePage in $targetPages) {
        $target = Join-Path $webRoot $relativePage
        if (-not (Test-Path -LiteralPath $target)) { continue }
        $content = [IO.File]::ReadAllText($target, [Text.Encoding]::UTF8)
        if ($content.Contains($scriptTag)) { continue }
        if ($content -notmatch "(?i)</body>") {
            throw "В странице нет </body>, вставка невозможна: $relativePage"
        }
        $patched = [regex]::Replace(
            $content,
            "(?i)</body>",
            "    $itemTranslationsScriptTag`r`n    $scriptTag`r`n</body>",
            1
        )
        [IO.File]::WriteAllText($target, $patched, (New-Object Text.UTF8Encoding($false)))
    }
}

function Get-AlecaFrameRendererPidsFromTrace {
    param([datetime]$StartedAt)
    # Начиная с Overwolf 0.317 командная строка renderer-процесса не содержит "AlecaFrame",
    # но Overwolf пишет PID каждого renderer в Trace-лог:
    #   ExtensionWebApp - Add renderer info for app '<uid>': [pid:NNNN]
    $traceRoot = Join-Path $env:LOCALAPPDATA "Overwolf\Log"
    $traces = @(Get-ChildItem -LiteralPath $traceRoot -Filter "Trace_*.log" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $StartedAt.AddMinutes(-5) } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 3)
    $rendererPattern = "Add renderer info for app '" + [regex]::Escape($appId) + "': \[pid:(\d+)\]"
    $found = New-Object System.Collections.Generic.List[int]
    foreach ($trace in $traces) {
        $lines = @(Get-Content -LiteralPath $trace.FullName -Tail 2000 -ErrorAction SilentlyContinue)
        foreach ($line in $lines) {
            if ($line -match $rendererPattern) {
                $tracePid = [int]$Matches[1]
                if (-not $found.Contains($tracePid)) { $found.Add($tracePid) }
            }
        }
    }
    return $found
}

function Get-AlecaFrameRenderer {
    param([datetime]$StartedAt = (Get-Date).AddMinutes(-30))
    $candidates = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -eq "OverwolfBrowser.exe" -and
            ($_.CommandLine -match "AlecaFrame" -or $_.CommandLine -match [regex]::Escape($appId))
        })
    if ($candidates.Count -gt 0) { return ($candidates | Select-Object -First 1) }
    foreach ($tracePid in (Get-AlecaFrameRendererPidsFromTrace -StartedAt $StartedAt)) {
        $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$tracePid" -ErrorAction SilentlyContinue
        if ($proc) { return $proc }
    }
    return $null
}

function Get-CurrentSessionLogLines {
    param([string]$Path, [datetime]$StartedAt, [int]$Tail = 160)
    $lines = @(Get-Content -LiteralPath $Path -Tail $Tail -Encoding UTF8 -ErrorAction SilentlyContinue)
    foreach ($line in $lines) {
        if ([string]$line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d{3})') {
            $timestamp = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss,fff', [Globalization.CultureInfo]::InvariantCulture)
            if ($timestamp -ge $StartedAt) { [string]$line }
        }
    }
}

function Assert-AlecaFrameSessionHealthy {
    param([datetime]$StartedAt)
    $traceRoot = Join-Path $env:LOCALAPPDATA "Overwolf\Log"
    $traces = @(Get-ChildItem -LiteralPath $traceRoot -Filter "Trace_*.log" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -ge $StartedAt } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 2)
    $blockedPattern = "Closing extension '" + [regex]::Escape($appId) + "' - '(HashMismatch|InvalidSignature|MissingFile|MissingData)'"
    $integrityPattern = "integrity error, try to recover"
    $hashPattern = "verification error.*Result: HashMismatch"
    foreach ($trace in $traces) {
        foreach ($line in (Get-CurrentSessionLogLines -Path $trace.FullName -StartedAt $StartedAt)) {
            if ($line -match $blockedPattern) {
                $reason = $Matches[1]
                Write-LauncherLog "Overwolf заблокировал AlecaFrame: $line"
                throw "Overwolf отказался загрузить AlecaFrame ($reason). Запуск остановлен, официальные файлы будут восстановлены. Подробности: $stateRoot\launcher.log."
            }
            if ($line -match $integrityPattern -or $line -match $hashPattern) {
                if ($line -match [regex]::Escape($appId)) {
                    Write-LauncherLog "Проверка целостности Overwolf отклонила изменённые файлы: $line"
                    throw "Проверка целостности Overwolf отклонила файлы русификации (HashMismatch, официальные файлы восстановлены автоматически). Запустите Start-AlecaFrame-RU.cmd ещё раз. Подробности: $stateRoot\launcher.log."
                }
            }
        }
    }
}

function Wait-OverwolfExtensionReady {
    param([datetime]$StartedAt)
    $traceRoot = Join-Path $env:LOCALAPPDATA "Overwolf\Log"
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        Start-Sleep -Milliseconds 500
        $trace = Get-ChildItem -LiteralPath $traceRoot -Filter "Trace_*.log" -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -ge $StartedAt.AddSeconds(-2) } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($trace) {
            $tail = Get-Content -LiteralPath $trace.FullName -Tail 500 -ErrorAction SilentlyContinue
            if ($tail -match "Loading extension '$appId") {
                Start-Sleep -Seconds 2
                return
            }
        }
    }
    Write-LauncherLog "Trace-лог Overwolf не найден; продолжаем по проверке renderer-процесса"
}

function Start-AlecaFrameAndWait {
    param([int]$TimeoutSeconds = 60, [datetime]$SessionStartedAt = (Get-Date))
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $nextLaunch = Get-Date
    do {
        Assert-AlecaFrameSessionHealthy -StartedAt $SessionStartedAt
        if ((Get-Date) -ge $nextLaunch) {
            Start-Process -FilePath $launcherExe -ArgumentList "-launchapp", $appId, "-from-desktop" -WindowStyle Hidden
            $nextLaunch = (Get-Date).AddSeconds(15)
        }
        Start-Sleep -Milliseconds 500
        $renderer = Get-AlecaFrameRenderer
        if ($renderer) { return $renderer }
    } while ((Get-Date) -lt $deadline)
    throw "AlecaFrame не запустился за отведённое время."
}

try {
    $overwolfInstall = Find-OverwolfInstall
    $overwolfExe = $overwolfInstall.Overwolf
    $launcherExe = $overwolfInstall.Launcher
    if (-not (Test-Path -LiteralPath $localizerSource)) { throw "Не найден файл перевода: $localizerSource" }
    if (-not (Test-Path -LiteralPath $itemTranslationsSource)) { throw "Не найден словарь названий предметов: $itemTranslationsSource" }

    $versionDirectory = Get-LatestVersionDirectory
    Write-LauncherLog "Запуск AlecaFrame RU для версии $($versionDirectory.Name)"

    # Перезапускаем Overwolf, чтобы расширение загрузилось со свежими официальными файлами.
    Get-Process -Name "Overwolf" -ErrorAction SilentlyContinue | Stop-Process
    Start-Sleep -Seconds 4
    Restore-OfficialFiles -Version $versionDirectory.Name -VersionPath $versionDirectory.FullName

    $overwolfStartedAt = Get-Date
    # Overwolf проверяет целостность расширений; report-only режим позволяет загрузить изменённые
    # файлы, только влияя на текущую сессию (официальный пакет и подписи не меняются).
    $overwolfArguments = @(
        "--ow-disable-features=extension-validation,read-opk-from-memory",
        "--ow-enable-features=force-validation-report-only"
    )
    Write-LauncherLog "Аргументы совместимости Overwolf: $($overwolfArguments -join ' ')"
    Start-Process -FilePath $overwolfExe -ArgumentList $overwolfArguments -WindowStyle Hidden
    Wait-OverwolfExtensionReady -StartedAt $overwolfStartedAt

    # Первый запуск идёт на нетронутых официальных файлах: так Overwolf проходит обычную
    # проверку целостности и инициализирует AlecaFrame.
    $null = Start-AlecaFrameAndWait -TimeoutSeconds 120 -SessionStartedAt $overwolfStartedAt
    Start-Sleep -Seconds 4

    Add-RussianFiles -VersionPath $versionDirectory.FullName
    $patchTime = Get-Date
    Write-LauncherLog "Файлы русификации внедрены; перезагружаем AlecaFrame"

    # Перезапускать Overwolf после внедрения нельзя: его проверка целостности вернёт
    # официальные файлы. Поэтому завершаем только renderer-процессы AlecaFrame,
    # а следующий -launchapp заново загрузит страницы с диска.
    $rendererPids = @(Get-AlecaFrameRendererPidsFromTrace -StartedAt $overwolfStartedAt)
    if ($rendererPids.Count -gt 0) {
        foreach ($rendererPid in $rendererPids) {
            Write-LauncherLog "Останавливаю renderer AlecaFrame pid $rendererPid для перезагрузки"
            Get-Process -Id $rendererPid -ErrorAction SilentlyContinue | Stop-Process -ErrorAction SilentlyContinue
        }
    }
    else {
        Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -eq "OverwolfBrowser.exe" -and
                ($_.CommandLine -match "AlecaFrame" -or $_.CommandLine -match [regex]::Escape($appId))
            } |
            ForEach-Object {
                Write-LauncherLog "Останавливаю renderer AlecaFrame pid $($_.ProcessId) для перезагрузки"
                Stop-Process -Id $_.ProcessId -ErrorAction SilentlyContinue
            }
    }
    Start-Sleep -Seconds 3

    $null = Start-AlecaFrameAndWait -TimeoutSeconds 120 -SessionStartedAt $overwolfStartedAt

    $loaded = $false
    $mainLog = Join-Path $env:LOCALAPPDATA "Overwolf\Log\Apps\AlecaFrame\MainWindow.html.log"
    for ($attempt = 0; $attempt -lt 120; $attempt++) {
        Start-Sleep -Milliseconds 500
        Assert-AlecaFrameSessionHealthy -StartedAt $overwolfStartedAt
        if (Test-Path -LiteralPath $mainLog) {
            $logItem = Get-Item -LiteralPath $mainLog
            if ($logItem.LastWriteTime -ge $patchTime.AddSeconds(-2)) {
                $tail = @(Get-CurrentSessionLogLines -Path $mainLog -StartedAt $patchTime -Tail 120)
                if ($tail -match [regex]::Escape($loadedMarker)) {
                    $loaded = $true
                    break
                }
            }
        }
    }
    if (-not $loaded) {
        throw "Скрипт русификации не загрузился. Подробности: $stateRoot\launcher.log"
    }

    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        Start-Sleep -Milliseconds 500
        Assert-AlecaFrameSessionHealthy -StartedAt $overwolfStartedAt
        if (-not (Get-AlecaFrameRenderer)) {
            throw "AlecaFrame закрылся сразу после загрузки русификации; официальные файлы будут восстановлены."
        }
    }
    Write-LauncherLog "Русский интерфейс загружен; AlecaFrame стабильно проработал 5 секунд"
}
catch {
    $launchFailure = $_.Exception.Message
    Write-LauncherLog "ERROR: $launchFailure"
    try {
        Get-Process -Name "Overwolf" -ErrorAction SilentlyContinue | Stop-Process
        Start-Sleep -Seconds 3
        if ($versionDirectory) {
            Restore-OfficialFiles -Version $versionDirectory.Name -VersionPath $versionDirectory.FullName
        }
    }
    catch {
        Write-LauncherLog "RESTORE ERROR: $($_.Exception.Message)"
    }
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.MessageBox]::Show(
        $launchFailure,
        "AlecaFrame RU: ошибка запуска",
        [Windows.Forms.MessageBoxButtons]::OK,
        [Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    exit 1
}
