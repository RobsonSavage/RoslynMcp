# Build and publish to user-local directory
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$installDir = Join-Path $env:LOCALAPPDATA "RoslynMcp"
$version = Get-Date -Format "yyyyMMddHHmmss"
$publishDir = Join-Path $installDir "versions\$version"
$projectPath = "src\RoslynMcp.Server\RoslynMcp.Server.csproj"

Write-Host "Building RoslynMcp.Server (Release)..."
dotnet publish $projectPath `
    -c Release `
    -o $publishDir `
    --self-contained false `
    -p:PublishSingleFile=false

if ($LASTEXITCODE -eq 0) {
    Write-Host "Published to: $publishDir" -ForegroundColor Green
} else {
    Write-Host "Build failed!" -ForegroundColor Red
    exit 1
}

# Clients start RoslynMcp\RoslynMcp.Server.exe. It is a copy of the published launcher whose DLL path
# points into the new version folder, the way dotnet tool builds its commands. A running server keeps
# the files of its own version, so an update does not have to wait for it to close.
$exe = Join-Path $installDir "RoslynMcp.Server.exe"
$dll = "RoslynMcp.Server.dll"
$launcher = [IO.File]::ReadAllBytes((Join-Path $publishDir "RoslynMcp.Server.exe"))
$text = [Text.Encoding]::GetEncoding(28591).GetString($launcher)
$dllPath = [Text.Encoding]::UTF8.GetBytes("versions\$version\$dll")
$at = $text.IndexOf("$dll`0", [StringComparison]::Ordinal)
if ($at -lt 0 -or $text.Substring($at + $dll.Length, $dllPath.Length).Trim([char]0)) {
    throw "The published launcher has no room for the DLL path, so $exe was not changed."
}
[Array]::Copy($dllPath, 0, $launcher, $at, $dllPath.Length)
[IO.File]::WriteAllBytes("$exe.new", $launcher)
# Windows renames a running launcher but does not delete it. A virus scan can hold the new file briefly.
for ($attempt = 1; ; $attempt++) {
    try {
        if (Test-Path -LiteralPath $exe) { [IO.File]::Replace("$exe.new", $exe, "$exe.$version.old") }
        else { [IO.File]::Move("$exe.new", $exe) }
        break
    }
    catch {
        if ($attempt -ge 10) { throw }
        Start-Sleep -Milliseconds 300
    }
}
Write-Host "Launcher: $exe" -ForegroundColor Cyan

# Remove what no server uses. Windows refuses to rename a version folder, or to delete a launcher or a
# DLL, while a server runs from it. Those stay until a later publish.
Get-ChildItem -Path "$exe.*.old" | Remove-Item -Force -ErrorAction SilentlyContinue
foreach ($old in @(Get-ChildItem -LiteralPath (Join-Path $installDir "versions") -Directory | Where-Object { $_.Name -ne $version })) {
    try {
        $doomed = $old.FullName
        if ($old.Name -notlike "*.deleting") {
            $doomed = "$doomed.deleting"
            [IO.Directory]::Move($old.FullName, $doomed)
        }
        Remove-Item -LiteralPath $doomed -Recurse -Force
    }
    catch { Write-Host "Kept $($old.Name): $($_.Exception.Message)" }
}
# Earlier releases published straight into the install folder.
$flatDll = Join-Path $installDir $dll
if (Test-Path -LiteralPath $flatDll) {
    try {
        Remove-Item -LiteralPath $flatDll -Force
        Get-ChildItem -LiteralPath $publishDir | Where-Object { $_.Name -ne "RoslynMcp.Server.exe" } |
            ForEach-Object { Join-Path $installDir $_.Name } | Where-Object { Test-Path -LiteralPath $_ } |
            Remove-Item -Recurse -Force
    }
    catch { Write-Host "Kept the files of the earlier release: $($_.Exception.Message)" }
}

try {
    & (Join-Path $PSScriptRoot "configure-clients.ps1")
}
catch {
    Write-Error "Server published, but client configuration failed: $($_.Exception.Message)"
    exit 1
}
