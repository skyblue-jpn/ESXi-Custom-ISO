##############################################################################################
# Build custom ESXi 6.7 ISOs for non HCL hardware and Zimaboard
# David Harrop
# February 2024
# Note: ESXi 6.7 ISO builds require legacy PowerCLI 12.7.0 (see README.md)
##############################################################################################

$ErrorActionPreference = "Stop"

# Realtek drivers used in this repo can be verified at
# https://vibsdepot.v-front.de & https://github.com/mcr-ksh/r8125-esxi

# Set ESXi depot base version
$baseESXiVer = "6.7"
$TOKEN = ""

# Download Flings from Broadcom here:
# https://community.broadcom.com/flings/home
# or
# https://higherlogicdownload.s3.amazonaws.com/BROADCOM/092f2b51-ca4c-4dca-abc0-070f25ade760/UploadedImages/Flings_Content/filename.zip

# Define archive source links and files
$flingUrl = "https://raw.githubusercontent.com/itiligent/ESXi-Custom-ISO/main/6-updates/"
$flingLocalSubDir = "6-updates"
# Final 3 updates
$manualUpdate1 = "ESXi670-202503001.zip"
$manualUpdate2 = "ESXi670-202403001.zip"
$manualUpdate3 = "ESXi670-202210001.zip"
$manualUpdateUrl1 = "https://itiligent-my.sharepoint.com/personal/david_itiligent_com_au/_layouts/15/guestaccess.aspx?share=EbN6obvpKXhGsVenUCTxaPUBvVx7qU6IqkRp197kbymeEw&e=C5CFrY&download=1"
$manualUpdateUrl2 = "https://itiligent-my.sharepoint.com/personal/david_itiligent_com_au/_layouts/15/guestaccess.aspx?share=ESq3p83jFIZKuWCiJLQ3Fw0Bo3UBmftUqQxuL-8k2Vft4Q&e=IfEnTg&download=1"
$manualUpdateUrl3 = "https://itiligent-my.sharepoint.com/personal/david_itiligent_com_au/_layouts/15/guestaccess.aspx?share=EWd-oVHhuZNJtwcm1c841lUBz8dVjJRBiw4RpJNJa4f8dw&e=v9IVHx&download=1"
$usbFling = "ESXi670-VMKUSB-NIC-FLING-39203948-offline_bundle-16780994.zip"
$realtek8168 = "net55-r8168-8.045a-napi-offline_bundle.zip"
$intelnic = "net-igb-5.3.2-99-offline_bundle.zip"
$nvmeFling = "nvme-community-driver_1.0.1.0-1vmw.670.0.0.8169922-offline_bundle-17658145.zip"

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

# Verify VMware.ImageBuilder availability (ESXi 6.7 requires legacy PowerCLI 12.7.0)
if (-not (Get-Module -ListAvailable -Name VMware.ImageBuilder)) {
    throw "Required module 'VMware.ImageBuilder' was not found. ESXi 6.7 requires an offline install of PowerCLI 12.7.0 (see README.md and 6-updates/VMware-PowerCLI-12.7.0-20091289-backup-archive.7z)."
}
Import-Module VMware.ImageBuilder -ErrorAction Stop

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
        Write-Host "1. 2025 extended support update $manualUpdate1"
        Write-Host "2. 2024 extended support update $manualUpdate2"
        Write-Host "3. 2022 final general support update $manualUpdate3"
        Write-Host "4. Choose image profile from VMware online index - REQUIRES BROADCOM TOKEN"
        Write-Host ""
        $choice = Read-Host "Enter your choice (1-4)"
    } while ($choice -notmatch "^[1-4]$")

    switch ($choice) {
        "1" {
            $manualUpdate1Path = Resolve-LocalPath $manualUpdate1
            Write-Host ""
            Write-Host "Checking/downloading $manualUpdate1Path & creating ESXi depot"
            if (-not (Test-Path -LiteralPath $manualUpdate1Path)) {
                Invoke-CrossPlatformDownload -Uri $manualUpdateUrl1 -OutFile $manualUpdate1Path
            }
            Add-EsxSoftwareDepot $manualUpdate1Path
            Start-Sleep -Seconds 2
            $imageProfiles = @(Get-EsxImageProfile | Where-Object { $_.Name -like "ESXi-$baseESXiVer*-standard*" } | Sort-Object -Property CreationTime -Descending)
        }

        "2" {
            $manualUpdate2Path = Resolve-LocalPath $manualUpdate2
            Write-Host ""
            Write-Host "Checking/downloading $manualUpdate2Path & creating ESXi depot"
            if (-not (Test-Path -LiteralPath $manualUpdate2Path)) {
                Invoke-CrossPlatformDownload -Uri $manualUpdateUrl2 -OutFile $manualUpdate2Path
            }
            Add-EsxSoftwareDepot $manualUpdate2Path
            Start-Sleep -Seconds 2
            $imageProfiles = @(Get-EsxImageProfile | Where-Object { $_.Name -like "ESXi-$baseESXiVer*-standard*" } | Sort-Object -Property CreationTime -Descending)
        }

        "3" {
            $manualUpdate3Path = Resolve-LocalPath $manualUpdate3
            Write-Host ""
            Write-Host "Checking/downloading $manualUpdate3Path & creating ESXi depot"
            if (-not (Test-Path -LiteralPath $manualUpdate3Path)) {
                Invoke-CrossPlatformDownload -Uri $manualUpdateUrl3 -OutFile $manualUpdate3Path
            }
            Add-EsxSoftwareDepot $manualUpdate3Path
            Start-Sleep -Seconds 2
            $imageProfiles = @(Get-EsxImageProfile | Where-Object { $_.Name -like "ESXi-$baseESXiVer*-standard*" } | Sort-Object -Property CreationTime -Descending)
        }

        "4" {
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
            Write-Host "ESXi-6.7.0-20221001001s-standard was the last general release"
        }
    }

    if ($imageProfiles.Count -eq 0) {
        throw "No ESXi $baseESXiVer standard image profiles found in the software depot."
    }

    Write-Host ""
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
    Write-Host "Finished retrieving latest ESXi $baseESXiVer bundle"
    Write-Host ""

    $nvmeFlingPath = Get-LocalOrDownloadedFile -FileName $nvmeFling -DownloadUrl "$flingUrl$nvmeFling" -SubDir $flingLocalSubDir
    $usbFlingPath = Get-LocalOrDownloadedFile -FileName $usbFling -DownloadUrl "$flingUrl$usbFling" -SubDir $flingLocalSubDir
    $realtek8168Path = Get-LocalOrDownloadedFile -FileName $realtek8168 -DownloadUrl "$flingUrl$realtek8168" -SubDir $flingLocalSubDir
    $intelnicPath = Get-LocalOrDownloadedFile -FileName $intelnic -DownloadUrl "$flingUrl$intelnic" -SubDir $flingLocalSubDir

    Write-Host ""
    Write-Host "Adding extra packages to the local depot"
    Write-Host ""

    Add-EsxSoftwareDepot $imageBundlePath
    Add-EsxSoftwareDepot $nvmeFlingPath
    Add-EsxSoftwareDepot $usbFlingPath
    Add-EsxSoftwareDepot $realtek8168Path
    Add-EsxSoftwareDepot $intelnicPath
    Add-EsxSoftwareDepot $ghettoVCBPath

    Write-Host ""
    Write-Host "Creating a custom profile"
    Write-Host ""

    $newProfileName = $imageProfile.Replace("standard", "nvme-usbnic-zimanic")
    $newProfile = New-EsxImageProfile -CloneProfile $imageProfile -Name $newProfileName -Vendor "Itiligent"
    Set-EsxImageProfile -ImageProfile $newProfile -AcceptanceLevel CommunitySupported

    Write-Host ""
    Write-Host "Injecting extra packages into the custom profile"
    Write-Host ""

    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "nvme-community" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "vmkusb-nic-fling" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "net55-r8168" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "net-igb" -Force
    Add-EsxSoftwarePackage -ImageProfile $newProfile -SoftwarePackage "ghettoVCB" -Force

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
