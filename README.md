# ☁️ Custom VMware ESXi ISO build scripts
## Inject consumer Intel & Realtek NIC & USB NIC drivers into ESXi installer ISO.

### [esxi9.ps1](https://raw.githubusercontent.com/itiligent/ESXi-Custom-ISO/main/esxi9.ps1)
- Builds ESXi 9.x ISO with USB NIC & __REALTEK NIC__ Fling drivers. (Zimaboard 1 & 2 compatible)

### [esxi8.ps1](https://github.com/itiligent/ESXi-Custom-ISO/blob/main/esxi8.ps1)
- Builds ESXi 8.x ISO with USB NIC & __REALTEK NIC__ Fling drivers. (Zimaboard 1 & 2 compatible)

### [esxi7.ps1](https://github.com/itiligent/ESXi-Custom-ISO/blob/main/esxi7.ps1)
- Builds an ESXi 7.x ISO with latest NVME, NIC & USB NIC Fling drivers + latest GhettoVCB backup. (Zimaboard 2 compatible)

### [esxi6.7.ps1](https://raw.githubusercontent.com/itiligent/ESXi-Custom-ISO/main/esxi6.7.ps1)
- Builds an ESXi 6.7 ISO with latest NVME & USB NIC drivers, Zimaboard Realtek 1GbE NIC driver + latest GhettoVCB backup. (Zimaboard 1 compatible)

---

## 🛠️ Instructions:
1. Download your preferred ESXi offline depot zip file (from Broadcom) and save it in the same directory as the script (or host it at a private URL).
2. Update your downloaded depot zip filename in the script:
   `$manualUpdate1 = "your-esxi-offline-bundle.zip"`
3. Update the (optional) private source download URL in the script:
   `$manualUpdateUrl1 = "your_custom_url.zip"`

> ⚠️ **Important:** Always verify the SHA256 checksum when downloading VMware sources. Official release checksums can be found [here](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/release-notes/esxi-update-and-patch-release-notes.html).

### 🛠️ PowerCLI Environment Setup (Cross-Platform: Windows / Linux / macOS):

> ℹ️ **Migration notice:** `VMware.PowerCLI` has been retired and replaced by **VCF PowerCLI (`VCF.PowerCLI`)**. New environments for **ESXi 7.x, 8.x, and 9.x** should install `VCF.PowerCLI` from the [PowerShell Gallery](https://www.powershellgallery.com/packages/VCF.PowerCLI).
>
> **Supported platforms:**
> - **Windows**: PowerShell 7.4+ (`pwsh`, recommended) or Windows PowerShell 5.1
> - **Linux / macOS**: PowerShell 7.4+ (`pwsh`)
> - **Python**: Python 3.11 or 3.12 recommended (required by `VMware.ImageBuilder`)

#### Windows only — enable PowerShell script execution
```powershell
# Enable local/downloaded scripts to run
Set-ExecutionPolicy Unrestricted -Scope CurrentUser

# Restore default policy afterwards
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
```
*(Linux and macOS do not enforce PowerShell execution policies.)*

### For ESXi 7.x, 8.x, and 9.x (VCF.PowerCLI):

1. **Install VCF PowerCLI** (if upgrading from legacy `VMware.PowerCLI`, uninstall legacy modules first to avoid conflicts):
   ```powershell
   # Optional: remove legacy VMware.PowerCLI modules if previously installed
   # Get-Module -ListAvailable VMware* | Where-Object Author -match VMware | Uninstall-Module -Force

   Install-Module -Name VCF.PowerCLI -Scope CurrentUser -Force
   ```

2. **Install Python and ImageBuilder dependencies (`six`, `psutil`, `lxml`, `pyopenssl`)**:

   - **Windows**:
     1. Install Python 3.11/3.12 (check **"Add Python to PATH"** and select **"Disable path length limit"** at the end).
     2. Create a virtual environment (or install into your Python environment) and install dependencies:
        ```powershell
        python -m venv .venv
        .\.venv\Scripts\python.exe -m pip install --upgrade pip
        .\.venv\Scripts\python.exe -m pip install six psutil lxml pyopenssl
        ```

   - **Linux / macOS**:
     Use a virtual environment (`venv` or `uv`) so system Python packages are not modified (PEP 668 safe):
     ```bash
     python3 -m venv .venv
     .venv/bin/python -m pip install --upgrade pip
     .venv/bin/python -m pip install six psutil lxml pyopenssl
     ```

3. **Configure PowerCLI `PythonPath` and CEIP settings**:

   - **Windows**:
     ```powershell
     Set-PowerCLIConfiguration -Scope User -ParticipateInCEIP $false
     Set-PowerCLIConfiguration -Scope User -PythonPath (Resolve-Path ".\.venv\Scripts\python.exe").Path
     ```
     *(Or point to your system `python.exe`, e.g., `C:\Users\$env:USERNAME\AppData\Local\Programs\Python\Python312\python.exe`.)*

   - **Linux / macOS**:
     ```powershell
     Set-PowerCLIConfiguration -Scope User -ParticipateInCEIP $false
     Set-PowerCLIConfiguration -Scope User -PythonPath (Resolve-Path "./.venv/bin/python").Path
     ```

4. **Restart your PowerShell session** so `VMware.ImageBuilder` loads the updated `PythonPath`.

5. **Update `$manualUpdate1` and `$manualUpdateUrl1`** in the script to point to your ESXi source depot.

6. **Run the build script**:
   ```powershell
   # Windows PowerShell 5.1 / PowerShell 7+
   .\esxi8.ps1

   # Linux / macOS (PowerShell 7+)
   pwsh -File ./esxi8.ps1
   ```
   *(Replace `esxi8.ps1` with `esxi7.ps1` or `esxi9.ps1` as needed. When running from a cloned repository, archived Fling packages under `<version>-updates/` are reused automatically.)*

### For ESXi 6.7 (Legacy Windows / PowerCLI 12.7.0)
```
1. Start with a FRESH Windows system (PowerCLI's uninstaller does not remove everything)

2. ESXi 6.7 ISOs require an older version of PowerCLI. You must OFFLINE INSTALL PowerCLI 12.7.0:
   (Backup archive included in 6-updates/VMware-PowerCLI-12.7.0-20091289-backup-archive.7z)

3. Extract contents of PowerCLI zip to %ProgramFiles%\WindowsPowerShell\Modules

4. Run: Get-ChildItem -Path $env:PROGRAMFILES\WindowsPowerShell\Modules\ -Recurse | Unblock-File

5. Update `$manualUpdate1` and `$manualUpdateUrl1` script settings to point to your ESXi source

6. Run the esxi6.7.ps1 script to build the 6.7 ISO.
```

- ESXi 6.7 Zimaboard/Zimablade users note:
  - Zimaboard's optional RTL 8125 2.5GbE NIC driver for ESXi 6.7 can be found [here](https://github.com/itiligent/ESXi-Custom-ISO/raw/main/6-updates/net-r8125-9.011.00-10.vib)
    - To manually install 2.5GbE driver: `esxcli software vib install -v net-r8125-9.011.00-10.vib`
    - To manually remove 2.5GbE driver: `esxcli software vib remove -n net-r8125`
    - Full duplex on the ESXi NIC & physical switch may give better performance, your mileage may vary

<p align="center">
  <img src="https://github.com/itiligent/ESXi-Custom-ISO/blob/main/6-updates/esxi-zimaboard-screenshot.PNG" width="750" alt="Screenshot">
</p>

- VMware Community Flings have been moved into the Broadcom universe at https://community.broadcom.com/flings/home
- The ESXi 6.7 script's Zimaboard RTL8168 NIC drivers were sourced from https://vibsdepot.v-front.de
- Optional RTL 8125 2.5GbE vibs for use with ESXi 6.7 were sourced from https://github.com/mcr-ksh/r8125-esxi
