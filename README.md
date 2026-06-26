# Windows 11 Enterprise — Unattended Hardened Deployment

Automated USB deployment toolkit for bulk Windows 11 Pro installs in enterprise environments. Boots, wipes disk 0, installs, and hardens — no technician interaction required.

---

## What it does

1. **Fully unattended install** — no prompts, no clicks
2. **Auto-targets disk 0** — wipes and creates a clean GPT/UEFI partition layout
3. **No local accounts** — OOBE is skipped entirely; domain join provides authentication
4. **Hardening at first boot** via `FirstLogonCommands` + `harden.ps1`

---

## Files

| File | Purpose |
|---|---|
| `autounattend.xml` | Windows answer file — controls disk, install, and OOBE |
| `harden.ps1` | Extended hardening PowerShell script (runs at first logon) |
| `make-usb.sh` | macOS script to build the bootable USB from the ISO |
| `Win11_23H2_English_x64v2.iso` | Source ISO (not committed to git) |

---

## Building the USB (macOS)

### Prerequisites

```bash
brew install wimlib
```

### Run

```bash
cd /path/to/Windows-11-Harden
chmod +x make-usb.sh
sudo ./make-usb.sh
```

The script will list available disks and prompt for confirmation before erasing anything.

To pass the disk directly (useful for automation):

```bash
sudo ./make-usb.sh /dev/disk4
```

---

## Hardening applied

| Control | Detail |
|---|---|
| Telemetry | AllowTelemetry = 0, DiagTrack service disabled |
| Cortana | Disabled via policy |
| Advertising ID | Disabled |
| SMBv1 | Disabled |
| WDigest | Disabled (prevents cleartext creds in memory) |
| NTLMv1 | Disabled (LmCompatibilityLevel = 5, NTLMv2 only) |
| LLMNR | Disabled |
| WPAD | Disabled |
| ASR rules | All 14 recommended rules enabled |
| Credential Guard | Enabled (requires VBS-capable hardware) |
| LSASS PPL | Enabled (RunAsPPL = 1) |
| BitLocker | XTS-AES-256, TPM protector, recovery key saved to C:\BitLockerKey.txt |
| Firewall | All profiles on, inbound blocked by default |
| Remote Desktop | Disabled (re-enable via GPO if needed) |
| Remote Registry | Disabled |
| AutoRun/AutoPlay | Disabled for all drive types |
| UAC | ConsentPromptBehaviorAdmin = 2 (always prompt) |
| Audit logging | Logon, Account Logon, Account Management, Policy Change, Privilege Use, System, Process Creation |
| Security event log | 256 MB |
| Guest account | Disabled |
| Built-in Administrator | Disabled |
| Unused Xbox/WMP services | Disabled |

---

## Customizing

**Time zone** — edit `autounattend.xml` line `<TimeZone>Eastern Standard Time</TimeZone>`

**Organization name** — update `<RegisteredOrganization>` and `<Organization>` fields in `autounattend.xml`

**Domain join** — add a `<JoinDomain>` block in the `specialize` pass of `autounattend.xml`:

```xml
<component name="Microsoft-Windows-UnattendedJoin" ...>
  <Identification>
    <JoinDomain>corp.example.com</JoinDomain>
    <Credentials>
      <Domain>corp.example.com</Domain>
      <Username>domain-join-svc</Username>
      <Password>REPLACE_ME</Password>
    </Credentials>
  </Identification>
</component>
```

> Store join credentials in a secrets manager, not in the answer file for production use. Consider using a dedicated low-privilege domain join service account.

**Product key** — add `<Key>XXXXX-XXXXX-XXXXX-XXXXX-XXXXX</Key>` under `<UserData>` in `autounattend.xml` for KMS/MAK activation.

---

## Notes

- Targets **disk 0** unconditionally. Unplug any secondary drives before booting if you need to be selective.
- BitLocker recovery keys are written to `C:\BitLockerKey.txt` on the local drive. Retrieve and escrow to AD/AAD before sealing the machine.
- The `harden.ps1` script path `X:\harden.ps1` refers to the USB drive letter as seen from WinPE. If Windows assigns a different letter, the script silently skips — all critical hardening is also in `autounattend.xml` `FirstLogonCommands`.
