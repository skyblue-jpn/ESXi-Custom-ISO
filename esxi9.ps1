##############################################################################################
# Build custom ESXi 9.x ISOs for non HCL hardware
# David Harrop
# March 2025
# Cross-platform (Windows / Linux / macOS) & VCF.PowerCLI compatible
##############################################################################################

$ErrorActionPreference = "Stop"

# Set ESXi depot base version
$baseESXiVer = "9"

# Download other VMware Flings from Broadcom here:
# https://support.broadcom.com/group/ecx/productdownloads?subfamily=Flings&freeDownloads=true

# Define Fling file names & download links (Adapt these with the versions you wish to use)
$flingUrl = "https://raw.githubusercontent.com/itiligent/ESXi-Custom-ISO/main/9-updates/" # Flings archived here in case they disappear again
$flingLocalSubDir = "9-updates"
$usbNicFling = "ESXi90-VMKUSB-NIC-FLING-84947163_24739691-component.zip"
$realtekNicFling = "VMware-Re-Driver_1.101.01-5vmw.800.1.0.20613240.zip"

# Define the ESXi depot zip file name & download link (Adapt these with the versions you wish to use)
# (Download from links, or run this script from the same directory as the local source files)
$manualUpdate1 = "VMware-ESXi-9.0.1.0.24957456-depot.zip"
$manualUpdateUrl1 = "https://itiligent-my.sharepoint.com/personal/david_itiligent_com_au/_layouts/15/guestaccess.aspx?share=IQAdHBTN4iY_T5j1krKjg717ATFvXL27Xf2b2oC1TlRs92k&e=oCjTcu&download=1"

# Ensure TLS 1.2+ on Windows PowerShell 5.1
if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }

function Resolve-LocalPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([System.IO.Path]::IsPathRooted($Path)) {
        return $Path
    }
    return (Join-Path $scriptDir $Path)
}

function Invoke-CrossPlatformDownload {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [Parameter(Mandatory = $true)][string]$OutFile
    )
    $params = @{
        Method  = "GET"
        Uri     = $Uri
        OutFile = $OutFile
    }
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        $params["UseBasicParsing"] = $true
    }
    Invoke-WebRequest @params
}

function Get-LocalOrDownloadedFile {
    param(
        [Parameter(Mandatory = $true)][string]$FileName,
        [Parameter(Mandatory = $true)][string]$DownloadUrl,
        [string]$SubDir = ""
    )
    $localPath = Resolve-LocalPath $FileName
    if (Test-Path -LiteralPath $localPath) {
        return $localPath
    }
    if ($SubDir) {
        $subDirPath = Join-Path (Join-Path $scriptDir $SubDir) $FileName
        if (Test-Path -LiteralPath $subDirPath) {
            return $subDirPath
        }
    }
    Invoke-CrossPlatformDownload -Uri $DownloadUrl -OutFile $localPath
    return $localPath
}

# Verify VCF.PowerCLI / VMware.ImageBuilder availability
if (-not (Get-Module -ListAvailable -Name VMware.ImageBuilder)) {
    throw "Required module 'VMware.ImageBuilder' was not found. Install VCF PowerCLI first: Install-Module -Name VCF.PowerCLI -Scope CurrentUser"
}
if (-not (Get-Module -ListAvailable -Name VCF.PowerCLI) -and (Get-Module -ListAvailable -Name VMware.PowerCLI)) {
    Write-Warning "Legacy VMware.PowerCLI detected. VMware.PowerCLI is retired; consider migrating to VCF.PowerCLI (Install-Module -Name VCF.PowerCLI -Scope CurrentUser)."
}
Import-Module VMware.ImageBuilder -ErrorAction Stop

$pythonPath = (Get-PowerCLIConfiguration -Scope Session).PythonPath
if ([string]::IsNullOrWhiteSpace($pythonPath) -or -not (Test-Path -LiteralPath $pythonPath)) {
    Write-Warning "PowerCLI PythonPath is not configured or invalid ('$pythonPath'). Configure it with: Set-PowerCLIConfiguration -Scope User -PythonPath <path-to-python>"
}

Write-Host ""
Write-Host "Preparing local ESXi depot and package files..."
Write-Host ""

try {
    # Clear any leftover depots in the current session
    Get-EsxSoftwareDepot | Remove-EsxSoftwareDepot

    $manualUpdate1Path = Resolve-LocalPath $manualUpdate1
    Write-Host ""
    Write-Host "Checking/downloading $manualUpdate1Path & creating ESXi depot"
    if (-not (Test-Path -LiteralPath $manualUpdate1Path)) {
        Invoke-CrossPlatformDownload -Uri $manualUpdateUrl1 -OutFile $manualUpdate1Path
    }

    # Always pass absolute paths to Add-EsxSoftwareDepot (relative paths fail on Linux/macOS)
    Add-EsxSoftwareDepot $manualUpdate1Path
    Start-Sleep -Seconds 5
    $imageProfiles = @(Get-EsxImageProfile | Where-Object { $_.Name -like "ESXi-$baseESXiVer*-standard*" } | Sort-Object -Property CreationTime -Descending)

    if ($imageProfiles.Count -eq 0) {
        throw "No ESXi $baseESXiVer standard image profiles found in depot '$manualUpdate1Path'."
    }

    # Print a list of available profiles to choose from
    for ($i = 0; $i -lt $imageProfiles.Count; $i++) {
        Write-Host "$($i + 1). $($imageProfiles[$i].Name) - Created on: $($imageProfiles[$i].CreationTime)"
    }

    # Validate the selection
    do {
        $rawSelection = Read-Host "Select an ESXi image profile (1-$($imageProfiles.Count))"
        $selection = 0
        $isValid = [int]::TryParse($rawSelection, [ref]$selection) -and ($selection -ge 1 -and $selection -le $imageProfiles.Count)
    } while (-not $isValid)

    $imageProfile = $imageProfiles[$selection - 1].Name

    Write-Host ""
    Write-Host "Exporting $imageProfile to an image bundle"
    Write-Host ""

    $imageBundlePath = Resolve-LocalPath "$imageProfile.zip"
    if (-not (Test-Path -LiteralPath $imageBundlePath)) {
        Export-EsxImageProfile -ImageProfile $imageProfile -ExportToBundle -FilePath $imageBundlePath
    }
    Get-EsxSoftwareDepot | Remove-EsxSoftwareDepot

    Write-Host ""
    Write-Host "Finished retrieving $imageProfile"
    Write-Host ""

    $usbNicFlingPath = Get-LocalOrDownloadedFile -FileName $usbNicFling -DownloadUrl "$flingUrl$usbNicFling" -SubDir $flingLocalSubDir
    $realtekNicFlingPath = Get-LocalOrDownloadedFile -FileName $realtekNicFling -DownloadUrl "$flingUrl$realtekNicFling" -SubDir $flingLocalSubDir

    Write-Host ""
    Write-Host "Adding extra packages to the local depot"
    Write-Host ""

    Add-EsxSoftwareDepot $imageBundlePath
    Add-EsxSoftwareDepot $usbNicFlingPath
    Add-EsxSoftwareDepot $realtekNicFlingPath

    Write-Host ""
    Write-Host "Creating a custom profile"
    Write-Host ""

    $newProfileName = $imageProfile.Replace("standard", "usbnic-realteknic")
    $newProfile = New-EsxImageProfile -CloneProfile $imageProfile -Name $newProfileName -Vendor "Itiligent"
    Set-EsxImageProfile -ImageProfile $newProfile -AcceptanceLevel CommunitySupported

    Write-Host ""
    Write-Host "Injecting extra packages into the custom profile"
    Write-Host ""

    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "vmkusb-nic-fling" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "if-re" -Force

    Write-Host ""
    Write-Host "Exporting the custom profile to an ISO..."
    Write-Host ""

    $isoPath = Resolve-LocalPath "$newProfileName.iso"
    Export-EsxImageProfile -ImageProfile $newProfile -ExportToIso -FilePath $isoPath -Force

    Write-Host ""
    Write-Host "Build complete!"
    Write-Host "Created ISO: $isoPath"
    Write-Host ""
}
finally {
    Get-EsxSoftwareDepot -ErrorAction SilentlyContinue | Remove-EsxSoftwareDepot -ErrorAction SilentlyContinue
}
