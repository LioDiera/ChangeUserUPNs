# Update User UPN and Email Script

PowerShell script for safely updating User Principal Names (UPN) and Email addresses in Active Directory.

## Features

- Interactive mode with prompts or command-line parameters
- Preview changes before applying
- Automatic backup and detailed logging
- Error handling and progress tracking
- OU browsing and search functionality
- Support for environments with different UPN and Email suffixes
- Automatic proxyAddresses cleanup

## Requirements

- PowerShell 5.1 or later
- Active Directory PowerShell module (RSAT)
- Appropriate AD permissions

## Quick Start

**Interactive mode:**
```powershell
.\Update-UserUPN.ps1
```

**With parameters:**
```powershell
.\Update-UserUPN.ps1 `
    -OldSuffix "contoso.com" `
    -NewSuffix "fabrikam.com" `
    -SearchBase "OU=Corp,DC=Contoso,DC=com" `
    -Server "DC1CT" `
    -UpdateType "UPN"
```

## Usage Examples

**Update UPN only:**
```powershell
.\Update-UserUPN.ps1 -OldSuffix "old.com" -NewSuffix "new.com" -SearchBase "OU=Users,DC=Contoso,DC=com" -Server "DC1" -UpdateType "UPN"
```

**Update Email only:**
```powershell
.\Update-UserUPN.ps1 -OldSuffix "old.com" -NewSuffix "new.com" -SearchBase "OU=Users,DC=Contoso,DC=com" -Server "DC1" -UpdateType "Email"
```

**Update Both:**
```powershell
.\Update-UserUPN.ps1 -OldSuffix "old.com" -NewSuffix "new.com" -SearchBase "OU=Users,DC=Contoso,DC=com" -Server "DC1" -UpdateType "Both"
```

## Rollback

If you need to undo changes, use the rollback mode with a backup CSV file:

**Interactive rollback (will prompt for backup file):**
```powershell
.\Update-UserUPN.ps1 -Rollback
```

**Rollback with specific backup file:**
```powershell
.\Update-UserUPN.ps1 -Rollback -BackupFilePath ".\Logs\UPN_Backup_20251001_154530.csv" -Server "DC1"
```

## Logs and Backups

All operations create files in the `Logs\` directory:
- `UPN_Update_YYYYMMDD_HHMMSS.log` - Operation logs
- `UPN_Backup_YYYYMMDD_HHMMSS.csv` - Backup of original values (used for rollback)

## Parameters

| Parameter | Description | Example |
|-----------|-------------|---------|
| -OldSuffix | Current suffix to replace | `"contoso.com"` |
| -NewSuffix | New suffix | `"fabrikam.com"` |
| -SearchBase | OU distinguished name | `"OU=Corp,DC=Contoso,DC=com"` |
| -Server | Domain controller name (optional if on DC) | `"DC1CT"` |
| -UpdateType | UPN, Email, or Both | `"UPN"` |
| -Rollback | Rollback mode | Switch |
| -BackupFilePath | Path to backup CSV for rollback | `".\Logs\UPN_Backup_*.csv"` |

## Best Practices

1. Review the preview carefully before confirming changes
2. Test on small OU before large deployments
3. Keep backup files until verified
4. Review logs after completion


