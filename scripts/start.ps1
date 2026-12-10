<#
.NOTES
    Author         : Chris Titus @christitustech
    Runspace Author: @DeveloperDurp
    GitHub         : https://github.com/ChrisTitusTech
    Version        : #{replaceme}
#>

param (
    [string]$Config,
    [ValidateSet("Standard", "Minimal", "Advanced", "")]
    [string]$Preset,
    [switch]$Offline
)

function Test-WinUtilOwnsFileProcess {
    <#
        .SYNOPSIS
            Whether the current process was launched with this script as its file target
    #>
    param(
        [string]$ScriptPath = $PSCommandPath,
        [string[]]$CommandLineArgs = [Environment]::GetCommandLineArgs()
    )

    if ([string]::IsNullOrWhiteSpace($ScriptPath)) { return $false }

    $hostOptionKinds = [ordered]@{
        Command           = "Command"
        EncodedCommand    = "Command"
        CommandWithArgs   = "Command"
        File              = "File"
        ConfigurationFile = "Value"
        ConfigurationName = "Value"
        CustomPipeName    = "Value"
        ExecutionPolicy   = "Value"
        InputFormat       = "Value"
        Interactive       = "Switch"
        Login             = "Switch"
        MTA               = "Switch"
        NoLogo            = "Switch"
        NonInteractive    = "Switch"
        NoProfile         = "Switch"
        NoProfileLoadTime = "Switch"
        OutputFormat      = "Value"
        PSConsoleFile     = "Value"
        SettingsFile      = "Value"
        SSHServerMode     = "Switch"
        STA               = "Switch"
        Version           = "Value"
        WindowStyle       = "Value"
        WorkingDirectory  = "Value"
        NoExit            = "NoExit"
    }
    $hostOptionAliases = @{
        c = "Command"; cwa = "Command"; e = "Command"; ec = "Command"; f = "File"
        noe = "NoExit"
        config = "Value"; ConfigName = "Value"; CustomPipe = "Value"; ep = "Value"; ex = "Value"
        i = "Switch"; Input = "Value"; In = "Value"; if = "Value"
        Output = "Value"; Out = "Value"; of = "Value"
        Settings = "Value"; Window = "Value"; w = "Value"; Working = "Value"; wd = "Value"
    }

    function Get-WinUtilHostOptionKind {
        param([string]$Argument)

        if ([string]::IsNullOrWhiteSpace($Argument) -or -not $Argument.StartsWith("-")) {
            return $null
        }

        $optionName = $Argument.TrimStart("-")
        if ($hostOptionAliases.ContainsKey($optionName)) {
            return $hostOptionAliases[$optionName]
        }

        # pwsh accepts any unambiguous prefix of a host option, such as -WorkingD.
        $matchingOptions = @($hostOptionKinds.Keys | Where-Object {
            $_.StartsWith($optionName, [StringComparison]::OrdinalIgnoreCase)
        })
        $matchingKinds = @($matchingOptions | ForEach-Object { $hostOptionKinds[$_] } | Select-Object -Unique)
        if ($matchingKinds.Count -eq 1) {
            return $matchingKinds[0]
        }

        return $null
    }

    :hostArguments for ($index = 1; $index -lt $CommandLineArgs.Count; $index++) {
        $optionKind = Get-WinUtilHostOptionKind -Argument $CommandLineArgs[$index]
        switch ($optionKind) {
            "Command" { return $false }
            "NoExit" { return $false }
            "Switch" { continue hostArguments }
            "File" {
                if ($index + 1 -ge $CommandLineArgs.Count) { return $false }
                $fileTarget = $CommandLineArgs[$index + 1]
                if ([string]::IsNullOrWhiteSpace($fileTarget) -or $fileTarget -eq "-") {
                    return $false
                }

                return [string]::Equals(
                    [IO.Path]::GetFullPath($fileTarget),
                    [IO.Path]::GetFullPath($ScriptPath),
                    [StringComparison]::OrdinalIgnoreCase
                )
            }
            "Value" {
                $index++
                continue hostArguments
            }
        }

        if ($CommandLineArgs[$index].StartsWith("-")) {
            continue
        }

        return [string]::Equals(
            [IO.Path]::GetFullPath($CommandLineArgs[$index]),
            [IO.Path]::GetFullPath($ScriptPath),
            [StringComparison]::OrdinalIgnoreCase
        )
    }

    return $false
}

# A headless script launched with powershell.exe/pwsh.exe -File owns its process and must set
# that process's exit code. An invoked or in-memory script must return without closing its caller.
$script:WinUtilIsFileProcess = Test-WinUtilOwnsFileProcess

$PARAM_OFFLINE = $false
if ($Offline) {
    $PARAM_OFFLINE = $true
}

if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    Write-Host "WinUtil is unable to run on your system. PowerShell execution is restricted by security policies." -ForegroundColor Red
    $global:LASTEXITCODE = 1
    if ($env:WINUTIL_HEADLESS_CHILD -eq "1" -or $script:WinUtilIsFileProcess) { exit 1 }
    return 1
}

function New-WinUtilElevationCommand {
    <#
        .SYNOPSIS
            Encodes the bound parameters for elevating an in-memory launch
    #>
    param(
        [hashtable]$Parameters = @{},
        [switch]$Headless
    )

    $launchData = @{
        Parameters = $Parameters
        Headless = [bool]$Headless
    }
    $serializedLaunch = [System.Management.Automation.PSSerializer]::Serialize($launchData)
    $launchPayload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($serializedLaunch))

    # Only base64 is embedded in executable text. User-controlled values are deserialized and
    # splatted as parameter data in the child, so quotes in Config cannot become PowerShell code.
    $bootstrap = @"
`$launchXml = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$launchPayload'))
`$launch = [System.Management.Automation.PSSerializer]::Deserialize(`$launchXml)
`$invokeParameters = `$launch.Parameters
if (`$launch.Headless) { `$env:WINUTIL_HEADLESS_CHILD = '1' }
`$remoteScript = [ScriptBlock]::Create((Invoke-RestMethod 'https://github.com/ChrisTitusTech/winutil/releases/latest/download/winutil.ps1'))
& `$remoteScript @invokeParameters
"@

    return [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
}

function New-WinUtilStagedRuntimeCommand {
    <#
        .SYNOPSIS
            Encodes the elevated bootstrap that stages the unpackaged runtime copy
    #>
    param(
        [string]$ScriptPath,
        [string]$PayloadPath,
        [string]$PayloadHash,
        [hashtable]$Parameters = @{},
        [string]$ErrorPath
    )

    $launchData = @{
        ScriptPath = $ScriptPath
        PayloadPath = $PayloadPath
        PayloadHash = $PayloadHash
        Parameters = $Parameters
        ErrorPath = $ErrorPath
    }
    $serializedLaunch = [System.Management.Automation.PSSerializer]::Serialize($launchData)
    $launchPayload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($serializedLaunch))

    # Only base64 is embedded in executable text; every path and parameter reaches the elevated
    # child as deserialized data. The child copies its own runtime out of the package directory,
    # so nothing it runs as Administrator was writable by the caller after elevation.
    $bootstrap = @"
`$launchXml = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$launchPayload'))
`$launch = [System.Management.Automation.PSSerializer]::Deserialize(`$launchXml)
`$runtimeDirectory = `$null
`$childExitCode = 1
try {
    `$runtimeRoot = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
    if (-not `$runtimeRoot) { throw "Could not locate a directory for the PowerShell copy." }
    `$runtimeRoot = (Resolve-Path -LiteralPath `$runtimeRoot -ErrorAction Stop).ProviderPath
    `$runtimePath = Join-Path `$runtimeRoot ("WinUtil-PowerShell-" + [guid]::NewGuid().ToString("N"))
    `$runtimeDirectory = New-Item -Path `$runtimePath -ItemType Directory -ErrorAction Stop

    `$robocopy = Join-Path ([Environment]::SystemDirectory) "robocopy.exe"
    `$packageDirectory = Join-Path `$PSHOME "AppxMetadata"
    `$packageFiles = "AppxManifest.xml", "AppxBlockMap.xml", "AppxSignature.p7x", "[Content_Types].xml" |
        ForEach-Object { Join-Path `$PSHOME `$_ }

    # Robocopy uses nonzero success codes, including 1 when it copied files.
    `$PSNativeCommandUseErrorActionPreference = `$false
    `$copyOutput = & `$robocopy `$PSHOME `$runtimeDirectory.FullName /E /MT:8 /R:0 /W:0 /XJ /NFL /NDL /NJH /NJS /NP /XD `$packageDirectory /XF @packageFiles
    `$copyCode = `$LASTEXITCODE
    if (`$copyCode -lt 0 -or `$copyCode -ge 8) {
        throw "Could not copy the PowerShell runtime (Robocopy exit code `$copyCode). `$(`$copyOutput -join ' ')"
    }

    `$executable = Join-Path `$runtimeDirectory.FullName "pwsh.exe"
    `$scriptPath = `$launch.ScriptPath
    if (-not `$scriptPath) {
        `$scriptPath = Join-Path `$runtimeDirectory.FullName "winutil.ps1"
        [IO.File]::Copy(`$launch.PayloadPath, `$scriptPath, `$true)
        if (-not `$launch.PayloadHash -or (Get-FileHash -LiteralPath `$scriptPath -Algorithm SHA256).Hash -ne `$launch.PayloadHash) {
            throw "The WinUtil startup payload changed before elevation."
        }
        Remove-Item -LiteralPath `$launch.PayloadPath -Force -ErrorAction SilentlyContinue
    }

    `$arguments = @("-ExecutionPolicy", "Bypass", "-NoProfile", "-File", `$scriptPath)
    foreach (`$parameter in `$launch.Parameters.GetEnumerator()) {
        if (`$parameter.Key -eq "Offline") {
            if (`$parameter.Value) { `$arguments += "-Offline" }
        } else {
            `$arguments += "-`$(`$parameter.Key):"
            `$arguments += [string]`$parameter.Value
        }
    }
    # ArgumentList keeps empty values; native argument passing drops them and the child would
    # bind one `-Name:` token against the next parameter's name.
    `$startInfo = [Diagnostics.ProcessStartInfo]::new(`$executable)
    `$startInfo.UseShellExecute = `$false
    `$startInfo.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    foreach (`$argument in `$arguments) { `$startInfo.ArgumentList.Add([string]`$argument) }
    `$child = [Diagnostics.Process]::Start(`$startInfo)
    `$child.WaitForExit()
    `$childExitCode = `$child.ExitCode
    `$child.Dispose()
} catch {
    try { [IO.File]::WriteAllText(`$launch.ErrorPath, `$_.Exception.Message) } catch { }
    `$childExitCode = 1
} finally {
    if (`$runtimeDirectory) {
        Remove-Item -LiteralPath `$runtimeDirectory.FullName -Recurse -Force -ErrorAction Continue
    }
}
exit `$childExitCode
"@

    return [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
}

function Test-WinUtilPackagedProcess {
    if (-not $script:WinUtilPackageApi) {
        # A runtime declaration avoids starting the C# compiler in both PowerShell processes.
        $assembly = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly(
            [Reflection.AssemblyName]::new("WinUtil.Startup"),
            [Reflection.Emit.AssemblyBuilderAccess]::Run
        )
        $module = $assembly.DefineDynamicModule("NativeMethods")
        $type = $module.DefineType("WinUtil.Startup.PackageIdentity", [Reflection.TypeAttributes]"Public, Abstract, Sealed")
        $method = $type.DefinePInvokeMethod(
            "GetCurrentPackageFullName", "kernel32.dll",
            [Reflection.MethodAttributes]"Public, Static, PinvokeImpl",
            [Reflection.CallingConventions]::Standard, [int],
            [type[]]@([uint32].MakeByRefType(), [IntPtr]),
            [Runtime.InteropServices.CallingConvention]::Winapi,
            [Runtime.InteropServices.CharSet]::None
        )
        $method.SetImplementationFlags($method.GetMethodImplementationFlags() -bor [Reflection.MethodImplAttributes]::PreserveSig)
        $script:WinUtilPackageApi = $type.CreateType()
    }

    $packageApi = $script:WinUtilPackageApi
    [uint32]$length = 0
    $result = $packageApi::GetCurrentPackageFullName([ref]$length, [IntPtr]::Zero)
    switch ($result) {
        122 { return $true }    # ERROR_INSUFFICIENT_BUFFER
        15700 { return $false } # APPMODEL_ERROR_NO_PACKAGE
        default { throw [System.ComponentModel.Win32Exception]::new($result) }
    }
}

function Get-WinUtilStartupScript {
    # The function's root AST holds WinUtil's source even when the caller invoked it with Invoke-Expression.
    $source = $MyInvocation.MyCommand.ScriptBlock.Ast
    while ($source.Parent) { $source = $source.Parent }
    return $source.Extent.Text
}

function Get-WinUtilStoreAliasTarget {
    param([string]$Path)

    # Windows PowerShell has no ResolveLinkTarget, so an unresolved alias is a normal result.
    try {
        $target = [IO.File]::ResolveLinkTarget($Path, $true)
        if ($target) { return $target.FullName }
    } catch { }
    return
}

function Get-WinUtilStoreRuntimePath {
    param([string]$Executable)

    $aliases = Join-Path ([Environment]::GetFolderPath("LocalApplicationData")) "Microsoft\WindowsApps"
    $windowsApps = Join-Path ([Environment]::GetFolderPath("ProgramFiles")) "WindowsApps"
    $directory = Split-Path -Parent $Executable
    $parentDirectory = Split-Path -Parent $directory
    $folder = Split-Path -Leaf $directory
    $families = "Microsoft.PowerShell_8wekyb3d8bbwe", "Microsoft.PowerShellPreview_8wekyb3d8bbwe"
    $isFamilyAlias = $parentDirectory -eq $aliases -and $folder -in $families
    $isPackagePath = $parentDirectory -eq $windowsApps -and $folder -match '^Microsoft\.PowerShell(?:Preview)?_.+_8wekyb3d8bbwe$'

    if ($directory -ne $aliases -and -not $isFamilyAlias -and -not $isPackagePath) { return }

    if ($directory -eq $PSHOME -and (Test-WinUtilPackagedProcess)) {
        # Reuse this runtime only when it is the selected executable, not another Store edition.
        return $PSHOME
    }

    $packages = @(Get-AppxPackage -Name "Microsoft.PowerShell*" -ErrorAction Stop | Where-Object {
        $_.PackageFamilyName -in $families -and $_.InstallLocation -and
            ($directory -eq $aliases -or $_.PackageFamilyName -eq $folder -or $_.InstallLocation -eq $directory)
    })

    if ($directory -eq $aliases -and $packages.Count -gt 1) {
        # Stable and Preview install the same flat alias. Resolve the alias so a side-by-side
        # install still names one package, and fall back to the stable edition when it cannot
        # be resolved rather than refusing to start.
        $target = Get-WinUtilStoreAliasTarget -Path $Executable
        if ($target) {
            $directory = Split-Path -Parent $target
            $packages = @($packages | Where-Object InstallLocation -eq $directory)
        }
        if ($packages.Count -gt 1) {
            $packages = @($packages | Where-Object PackageFamilyName -eq $families[0])
        }
    }

    if ($packages.Count -ne 1) {
        throw "Could not resolve the Store PowerShell runtime for '$Executable'."
    }
    return $packages[0].InstallLocation
}

function Get-WinUtilStartupTarget {
    param([bool]$Elevated, [bool]$Core)

    if ($Elevated) {
        if ($Core) {
            $expectsUnpackaged = $env:WINUTIL_EXPECT_UNPACKAGED -eq "1"
            $env:WINUTIL_EXPECT_UNPACKAGED = $null
            if (Test-WinUtilPackagedProcess) {
                if ($expectsUnpackaged) { throw "The relaunched PowerShell still has a package identity." }
                return @{ RuntimeSource = $PSHOME }
            }
        }
        return
    }

    $pwsh = Get-Command pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pwsh) {
        return @{
            Executable = $pwsh.Source
            RuntimeSource = Get-WinUtilStoreRuntimePath -Executable $pwsh.Source
            Elevate = $true
        }
    }
    return @{ Executable = (Get-Command powershell.exe -CommandType Application -ErrorAction Stop).Source; Elevate = $true }
}

function Get-WinUtilFileLaunchArguments {
    param(
        [string]$ScriptPath,
        [System.Collections.IDictionary]$Parameters
    )

    "-ExecutionPolicy", "Bypass", "-NoProfile", "-File", $ScriptPath
    foreach ($parameter in $Parameters.GetEnumerator()) {
        if ($parameter.Key -eq "Offline") {
            if ($parameter.Value) { "-Offline" }
        } else {
            # A separate value after the colon keeps strings like "-Offline" from being parsed as switches.
            "-$($parameter.Key):", [string]$parameter.Value
        }
    }
}

function New-WinUtilUnpackagedStartInfo {
    param(
        [string]$Executable,
        [string]$ScriptPath,
        [System.Collections.IDictionary]$Parameters
    )

    $launch = [Diagnostics.ProcessStartInfo]::new($Executable)
    $launch.UseShellExecute = $false
    $launch.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    $launch.Environment["WINUTIL_EXPECT_UNPACKAGED"] = "1"
    foreach ($argument in (Get-WinUtilFileLaunchArguments -ScriptPath $ScriptPath -Parameters $Parameters)) {
        $launch.ArgumentList.Add($argument)
    }
    return $launch
}

function Invoke-WinUtilStartupProcess {
    param(
        [string]$Executable,
        [string]$RuntimeSource,
        [string]$ScriptPath,
        [hashtable]$Parameters,
        [switch]$Elevate
    )

    $runtimeDirectory = $null
    $payloadPath = $null
    $payloadHash = $null
    $startupErrorPath = $null
    $child = $null
    try {
        $headless = [bool]($Parameters.Config -or $Parameters.Preset)

        if ($Elevate -and $RuntimeSource) {
            # The elevated child copies the runtime itself. Doing the copy here would put the
            # executable that runs as Administrator in a directory the caller can rewrite.
            if (-not $ScriptPath) {
                $payloadPath = Join-Path ([IO.Path]::GetTempPath()) ("WinUtil-Payload-" + [guid]::NewGuid().ToString("N") + ".ps1")
                $payloadBytes = [Text.Encoding]::UTF8.GetBytes((Get-WinUtilStartupScript))
                $hasher = [Security.Cryptography.SHA256]::Create()
                try {
                    $payloadHash = [BitConverter]::ToString($hasher.ComputeHash($payloadBytes)).Replace('-', '')
                } finally {
                    $hasher.Dispose()
                }
                [IO.File]::WriteAllBytes($payloadPath, $payloadBytes)
            }
            $startupErrorPath = Join-Path ([IO.Path]::GetTempPath()) ("WinUtil-Startup-" + [guid]::NewGuid().ToString("N") + ".txt")
            Write-Host "WinUtil needs to be run as Administrator. Attempting to relaunch."
            $arguments = "-NoProfile", "-EncodedCommand", (New-WinUtilStagedRuntimeCommand -ScriptPath $ScriptPath -PayloadPath $payloadPath -PayloadHash $payloadHash -Parameters $Parameters -ErrorPath $startupErrorPath)
            # Start-Process resolves an explicit working directory as a wildcard path.
            $workingDirectory = [System.Management.Automation.WildcardPattern]::Escape((Get-Location -PSProvider FileSystem).ProviderPath)
            $child = Start-Process -FilePath (Join-Path $RuntimeSource "pwsh.exe") -ArgumentList $arguments -WorkingDirectory $workingDirectory -Verb RunAs -PassThru -ErrorAction Stop
            Wait-Process -InputObject $child -ErrorAction Stop
            $exitCode = $child.ExitCode
            if ($exitCode -ne 0 -and (Test-Path -LiteralPath $startupErrorPath)) {
                throw (Get-Content -LiteralPath $startupErrorPath -Raw).Trim()
            }
            return $exitCode
        }

        if ($RuntimeSource) {
            Write-Host "Preparing an unpackaged copy of PowerShell for WinUtil."
            $runtimeRoot = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
            if (-not $runtimeRoot) { throw "Could not locate a directory for the PowerShell copy." }
            $runtimeRoot = (Resolve-Path -LiteralPath $runtimeRoot -ErrorAction Stop).ProviderPath
            $runtimePath = Join-Path $runtimeRoot ("WinUtil-PowerShell-" + [guid]::NewGuid().ToString("N"))
            $runtimeDirectory = New-Item -Path $runtimePath -ItemType Directory -ErrorAction Stop

            $robocopy = Join-Path ([Environment]::SystemDirectory) "robocopy.exe"
            $packageDirectory = Join-Path $RuntimeSource "AppxMetadata"
            $packageFiles = "AppxManifest.xml", "AppxBlockMap.xml", "AppxSignature.p7x", "[Content_Types].xml" |
                ForEach-Object { Join-Path $RuntimeSource $_ }

            # Robocopy uses nonzero success codes, including 1 when it copied files.
            $PSNativeCommandUseErrorActionPreference = $false
            $copyOutput = & $robocopy $RuntimeSource $runtimeDirectory.FullName /E /MT:8 /R:0 /W:0 /XJ /NFL /NDL /NJH /NJS /NP /XD $packageDirectory /XF @packageFiles
            $copyCode = $LASTEXITCODE
            if ($copyCode -lt 0 -or $copyCode -ge 8) {
                throw "Could not copy the PowerShell runtime (Robocopy exit code $copyCode). $($copyOutput -join ' ')"
            }

            $Executable = Join-Path $runtimeDirectory.FullName "pwsh.exe"
            if (-not $ScriptPath) {
                $ScriptPath = Join-Path $runtimeDirectory.FullName "winutil.ps1"
                [IO.File]::WriteAllText($ScriptPath, (Get-WinUtilStartupScript))
            }
        }

        if ($Elevate) {
            Write-Host "WinUtil needs to be run as Administrator. Attempting to relaunch."
            $arguments = if ($ScriptPath) {
                # Start-Process joins argument tokens into a Windows command line.
                Get-WinUtilFileLaunchArguments -ScriptPath $ScriptPath -Parameters $Parameters | ForEach-Object {
                    '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
                }
            } else {
                "-ExecutionPolicy", "Bypass", "-NoProfile", "-EncodedCommand",
                    (New-WinUtilElevationCommand -Parameters $Parameters -Headless:$headless)
            }
            # Start-Process resolves an explicit working directory as a wildcard path.
            $workingDirectory = [System.Management.Automation.WildcardPattern]::Escape((Get-Location -PSProvider FileSystem).ProviderPath)
            $child = Start-Process -FilePath $Executable -ArgumentList $arguments -WorkingDirectory $workingDirectory -Verb RunAs -PassThru -ErrorAction Stop
        } else {
            $launch = New-WinUtilUnpackagedStartInfo -Executable $Executable -ScriptPath $ScriptPath -Parameters $Parameters
            $child = [Diagnostics.Process]::Start($launch)
        }

        if ($runtimeDirectory -or $headless) {
            Wait-Process -InputObject $child -ErrorAction Stop
            return $child.ExitCode
        }
    } finally {
        # Ctrl+C can stop the wait while the child still needs its runtime.
        if ($runtimeDirectory -and ($null -eq $child -or $child.HasExited)) {
            $resolvedPath = (Resolve-Path -LiteralPath $runtimeDirectory.FullName -ErrorAction SilentlyContinue).ProviderPath
            if ($resolvedPath -and (Split-Path -Parent $resolvedPath).TrimEnd('\') -eq $runtimeRoot.TrimEnd('\') -and
                (Split-Path -Leaf $resolvedPath) -match '^WinUtil-PowerShell-[0-9a-f]{32}$' -and
                -not ((Get-Item -LiteralPath $resolvedPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                Remove-Item -LiteralPath $resolvedPath -Recurse -Force -ErrorAction Continue
            }
        }
        # The elevated bootstrap deletes the payload after copying it, so only remove it here
        # when no child took over, mirroring the runtime directory guard below.
        if ($payloadPath -and ($null -eq $child -or $child.HasExited)) {
            Remove-Item -LiteralPath $payloadPath -Force -ErrorAction SilentlyContinue
        }
        if ($startupErrorPath) {
            Remove-Item -LiteralPath $startupErrorPath -Force -ErrorAction SilentlyContinue
        }
        if ($child) { $child.Dispose() }
    }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
$startupTarget = $null
$launchExitCode = $null
try {
    $startupTarget = Get-WinUtilStartupTarget -Elevated $isAdmin -Core ($PSVersionTable.PSEdition -eq "Core")
    if ($startupTarget) {
        $launchParameters = @{}
        foreach ($parameter in $PSBoundParameters.GetEnumerator()) {
            $launchParameters[$parameter.Key] = if ($parameter.Value -is [switch]) {
                [bool]$parameter.Value
            } else {
                $parameter.Value
            }
        }
        $launchExitCode = Invoke-WinUtilStartupProcess @startupTarget -ScriptPath $PSCommandPath -Parameters $launchParameters
    }
} catch {
    Write-Host "WinUtil could not start: $($_.Exception.Message)" -ForegroundColor Red
    $launchExitCode = 1
}

if ($startupTarget -or $null -ne $launchExitCode) {
    if ($null -ne $launchExitCode) {
        $global:LASTEXITCODE = $launchExitCode
        if ($env:WINUTIL_HEADLESS_CHILD -eq "1" -or $script:WinUtilIsFileProcess) { exit $launchExitCode }
        return $launchExitCode
    }
    return
}

# Variable to sync between runspaces
$sync = [Hashtable]::Synchronized(@{})
$sync.version = "#{replaceme}"
$sync.IsLocalCompile = "#{islocalcompile}" -eq "true"
$sync.configs = @{}
$sync.Buttons = [System.Collections.Generic.List[PSObject]]::new()
$sync.preferences = @{}
# Name of the job currently running, or $null when idle. Owned by Start-WinUtilJob.
$sync.ActiveJob = $null
# User actions waiting for the slot, oldest first. Changed only under $sync.SyncRoot.
$sync.JobQueue = [System.Collections.Generic.List[object]]::new()
# True from a job's release until the queued job that follows it claims the slot, so a new action
# cannot take the slot ahead of the queue.
$sync.JobHandoff = $false
# A modal close question must not start a different queued job behind its prompt.
$sync.JobClosePromptOpen = $false
# Serializes worker-pool startup with recycling and shutdown.
$sync.RunspacePoolLock = [object]::new()
# Serializes the speculative and UI-thread taskbar overlay renderers.
$sync.AssetRenderLock = [object]::new()
$sync.RenderedAssetCache = [Hashtable]::Synchronized(@{})
# Every step recorded by Measure-WinUtilStep, from any thread
$sync.StepTimings = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
# Every error logged, so a job can report that something went wrong even when it did not throw
$sync.LoggedErrors = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
$sync.StartedAt = Get-Date
$sync.selectedAppx = [System.Collections.Generic.List[string]]::new()
$sync.selectedApps = [System.Collections.Generic.List[string]]::new()
$sync.selectedTweaks = [System.Collections.Generic.List[string]]::new()
$sync.selectedToggles = [System.Collections.Generic.List[string]]::new()
$sync.selectedFeatures = [System.Collections.Generic.List[string]]::new()
$sync.currentTab = "Install"

$dateTime = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
$winutildir = "$env:LocalAppData\winutil"
$sync.winutildir = $winutildir

# Written by Write-WinUtilLog. Not a transcript, as that only records this runspace and misses
# everything from the UI thread and the jobs.
$sync.logPath = "$winutildir\logs\winutil_$dateTime.log"

$Host.UI.RawUI.WindowTitle = "WinUtil"
Clear-Host
