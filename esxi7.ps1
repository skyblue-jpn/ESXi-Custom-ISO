##############################################################################################
# Build custom ESXi 7.x ISOs for non HCL hardware
# David Harrop
# February 2024
# Cross-platform (Windows / Linux / macOS) & VCF.PowerCLI compatible
##############################################################################################

$ErrorActionPreference = "Stop"

# Set ESXi depot base version
$baseESXiVer = "7"
$TOKEN = ""

# Download Flings from Broadcom here:
# https://community.broadcom.com/flings/home
# or
# https://higherlogicdownload.s3.amazonaws.com/BROADCOM/092f2b51-ca4c-4dca-abc0-070f25ade760/UploadedImages/Flings_Content/filename.zip

# Define source links
$flingUrl = "https://raw.githubusercontent.com/itiligent/ESXi-Custom-ISO/main/7-updates/"
$flingLocalSubDir = "7-updates"
$nvmeFling = "nvme-community-driver_1.0.1.0-3vmw.700.1.0.15843807-component-18902434.zip"
$nicFling = "Net-Community-Driver_1.2.7.0-1vmw.700.1.0.15843807_19480755.zip"
$usbFling = "ESXi703-VMKUSB-NIC-FLING-55634242-component-19849370.zip"

# Nominate a custom ESXi depot zip file:
# (Run this script in the same directory as file $manualUpdate1 to build locally without downloading)
$manualUpdate1 = "ESXi-7.0U3s-24585291-standard.zip"
# Custom ESXi depot zip file link:
$manualUpdateUrl1 = "https://itiligent-my.sharepoint.com/personal/david_itiligent_com_au/_layouts/15/guestaccess.aspx?share=ET5ST6mX6-xIu7UYHHTBO0YBKq2D2aqnraimBSZq_K6FvA&e=aTBhUt&download=1"

# Define GhettoVCB repo for latest release download via GitHub API
$ghettoUrl = "https://api.github.com/repos/lamw/ghettoVCB/releases/latest"
$ghettoVCB = "vghetto-ghettoVCB-offline-bundle-7x.zip"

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

try {
    # Clear any leftover depots in the current session
    Get-EsxSoftwareDepot | Remove-EsxSoftwareDepot

    $ghettoVCBPath = Resolve-LocalPath $ghettoVCB
    if (-not (Test-Path -LiteralPath $ghettoVCBPath)) {
        # Set up user agent to avoid GitHub API rate limiting issues
        $headers = @{
            "User-Agent" = "PowerShell"
        }

        # Fetch the latest release information from GitHub API
        $response = Invoke-RestMethod -Uri $ghettoUrl -Headers $headers

        # Extract the download URL for the specific asset
        $ghettoDownloadUrl = $response.assets | Where-Object { $_.name -eq $ghettoVCB } | Select-Object -ExpandProperty browser_download_url
        if ([string]::IsNullOrWhiteSpace($ghettoDownloadUrl)) {
            throw "Could not find asset '$ghettoVCB' in GitHub release '$ghettoUrl'."
        }

        # Download the file
        Invoke-CrossPlatformDownload -Uri $ghettoDownloadUrl -OutFile $ghettoVCBPath
    }

    Write-Host ""
    Write-Host "Retrieving latest ESXi $baseESXiVer release information..."
    Write-Host ""

    # Prompt user for update choice
    do {
        Write-Host "Choose a specific release:"
        Write-Host "1. Manually downloaded depot $manualUpdate1"
        Write-Host "2. Choose image profile from VMware online index - REQUIRES BROADCOM TOKEN"
        Write-Host ""
        $choice = Read-Host "Enter your choice (1-2)"
    } while ($choice -notmatch "^[1-2]$")

    switch ($choice) {
        "1" {
            $manualUpdate1Path = Resolve-LocalPath $manualUpdate1
            Write-Host ""
            Write-Host "Checking/downloading $manualUpdate1Path & creating ESXi depot"
            if (-not (Test-Path -LiteralPath $manualUpdate1Path)) {
                Invoke-CrossPlatformDownload -Uri $manualUpdateUrl1 -OutFile $manualUpdate1Path
            }
            # Always pass absolute paths to Add-EsxSoftwareDepot (relative paths fail on Linux/macOS)
            Add-EsxSoftwareDepot $manualUpdate1Path
            Start-Sleep -Seconds 2
            $imageProfiles = @(Get-EsxImageProfile | Where-Object { $_.Name -like "ESXi-$baseESXiVer*-standard*" } | Sort-Object -Property CreationTime -Descending)
        }

        "2" {
            if ([string]::IsNullOrWhiteSpace($TOKEN)) {
                throw "Broadcom download token (`$TOKEN) is empty. Set `$TOKEN at the top of this script before using the online depot."
            }
            Write-Host ""
            Write-Host "Downloading vmw-depot-index.xml & building ESXi depot, please be patient..."
            # Retrieve available image profiles from VMware
            Add-EsxSoftwareDepot "https://dl.broadcom.com/$TOKEN/PROD/COMP/ESX_HOST/main/vmw-depot-index.xml"
            Start-Sleep -Seconds 2
            $imageProfiles = @(Get-EsxImageProfile | Where-Object { $_.Name -like "ESXi-$baseESXiVer*-standard*" } | Sort-Object -Property CreationTime -Descending)
            Write-Host ""
            Write-Host "ESXi-7.0U3s-24585291-standard.zip was the last public download"
        }
    }

    if ($imageProfiles.Count -eq 0) {
        throw "No ESXi $baseESXiVer standard image profiles found in the software depot."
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

    $nvmeFlingPath = Get-LocalOrDownloadedFile -FileName $nvmeFling -DownloadUrl "$flingUrl$nvmeFling" -SubDir $flingLocalSubDir
    $nicFlingPath = Get-LocalOrDownloadedFile -FileName $nicFling -DownloadUrl "$flingUrl$nicFling" -SubDir $flingLocalSubDir
    $usbFlingPath = Get-LocalOrDownloadedFile -FileName $usbFling -DownloadUrl "$flingUrl$usbFling" -SubDir $flingLocalSubDir

    Write-Host ""
    Write-Host "Adding extra packages to the local depot"
    Write-Host ""

    Add-EsxSoftwareDepot $imageBundlePath
    Add-EsxSoftwareDepot $nvmeFlingPath
    Add-EsxSoftwareDepot $nicFlingPath
    Add-EsxSoftwareDepot $usbFlingPath
    Add-EsxSoftwareDepot $ghettoVCBPath

    Write-Host ""
    Write-Host "Creating a custom profile"
    Write-Host ""

    $newProfileName = $imageProfile.Replace("standard", "nvme-nic-usb")
    $newProfile = New-EsxImageProfile -CloneProfile $imageProfile -Name $newProfileName -Vendor "Itiligent"
    Set-EsxImageProfile -ImageProfile $newProfile -AcceptanceLevel CommunitySupported

    Write-Host ""
    Write-Host "Injecting extra packages into the custom profile"
    Write-Host ""

    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "nvme-community" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "net-community" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "vmkusb-nic-fling" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "ghettoVCB" -Force

    # USB NIC FLING BUG WORKAROUND:
    # If later than U1 usb-nic driver packages are injected, this breaks direct ISO export, however bundle creation injects fine.
    # So first we create a bundle with all the drivers and then build the ISO from this bundle...
    Write-Host ""
    Write-Host "Exporting the custom profile to a custom bundle..."
    Write-Host ""

    $customBundlePath = Resolve-LocalPath "$newProfileName.zip"
    Export-EsxImageProfile -ImageProfile $newProfile -ExportToBundle -FilePath $customBundlePath -Force
    Get-EsxSoftwareDepot | Remove-EsxSoftwareDepot

    Write-Host ""
    Write-Host "Exporting the custom bundle to an ISO..."
    Write-Host ""

    # Create the ISO from the bundle
    Add-EsxSoftwareDepot -DepotUrl $customBundlePath
    Set-EsxImageProfile -ImageProfile $newProfile -AcceptanceLevel CommunitySupported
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
