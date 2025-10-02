<#
.SYNOPSIS
    Updates User Principal Names (UPN) and/or Email addresses in Active Directory.

.DESCRIPTION
    This script provides a safe, interactive way to update UPNs and email addresses for users
    in a specified OU. It includes validation, preview mode, backup, and detailed logging.

.PARAMETER OldSuffix
    The current UPN/email suffix to replace (e.g., "contoso.com")

.PARAMETER NewSuffix
    The new UPN/email suffix (e.g., "contoso.xyz")

.PARAMETER SearchBase
    The OU distinguished name to search (e.g., "OU=Corp,DC=contoso,DC=com")

.PARAMETER Server
    The domain controller to use for the operation (optional if running on a DC)

.PARAMETER UpdateType
    What to update: "UPN", "Email", or "Both"

.PARAMETER Rollback
    Rollback changes using a backup CSV file

.PARAMETER BackupFilePath
    Path to the backup CSV file for rollback (optional, will prompt if not provided)

.EXAMPLE
    .\Update-UserUPN.ps1
    Run interactively with prompts

.EXAMPLE
    .\Update-UserUPN.ps1 -OldSuffix "contoso.com" -NewSuffix "contoso.xyz" -SearchBase "OU=Corp,DC=contoso,DC=com" -Server "DC1CT" -UpdateType "UPN"
    Update UPN with parameters

.EXAMPLE
    .\Update-UserUPN.ps1 -Rollback
    Rollback changes interactively (will prompt for backup file)

.NOTES
    Author: GitHub Copilot
    Date: October 1, 2025
    Requires: ActiveDirectory PowerShell module
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$OldSuffix,
    
    [Parameter(Mandatory = $false)]
    [string]$NewSuffix,
    
    [Parameter(Mandatory = $false)]
    [string]$SearchBase,
    
    [Parameter(Mandatory = $false)]
    [string]$Server,
    
    [Parameter(Mandatory = $false)]
    [ValidateSet("UPN", "Email", "Both")]
    [string]$UpdateType,
    
    [Parameter(Mandatory = $false)]
    [switch]$Rollback,
    
    [Parameter(Mandatory = $false)]
    [string]$BackupFilePath
)

#Requires -Modules ActiveDirectory

# Import required module
try {
    Import-Module ActiveDirectory -ErrorAction Stop
}
catch {
    Write-Error "Failed to import ActiveDirectory module. Please ensure RSAT tools are installed."
    exit 1
}

# Set up logging
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$logPath = Join-Path $PSScriptRoot "Logs"
if (-not (Test-Path $logPath)) {
    New-Item -Path $logPath -ItemType Directory -Force | Out-Null
}
$logFile = Join-Path $logPath "UPN_Update_$timestamp.log"
$backupFile = Join-Path $logPath "UPN_Backup_$timestamp.csv"

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARNING", "ERROR", "SUCCESS")]
        [string]$Level = "INFO"
    )
    
    $logMessage = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [$Level] $Message"
    Add-Content -Path $logFile -Value $logMessage
    
    switch ($Level) {
        "ERROR"   { Write-Host $Message -ForegroundColor Red }
        "WARNING" { Write-Host $Message -ForegroundColor Yellow }
        "SUCCESS" { Write-Host $Message -ForegroundColor Green }
        default   { Write-Host $Message }
    }
}

# ============================================
# ROLLBACK MODE
# ============================================
if ($Rollback) {
    Write-Log "=== UPN/Email Rollback Started ===" "INFO"
    
    # Get backup file path
    if (-not $BackupFilePath) {
        Write-Host "`nAvailable backup files:" -ForegroundColor Cyan
        $backupFiles = Get-ChildItem -Path $logPath -Filter "UPN_Backup_*.csv" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
        
        if ($backupFiles.Count -eq 0) {
            Write-Log "No backup files found in $logPath" "ERROR"
            exit 1
        }
        
        for ($i = 0; $i -lt $backupFiles.Count; $i++) {
            Write-Host "  $($i + 1). $($backupFiles[$i].Name) - $(Get-Date $backupFiles[$i].LastWriteTime -Format 'yyyy-MM-dd HH:mm:ss')"
        }
        
        $choice = Read-Host "`nSelect a backup file (1-$($backupFiles.Count))"
        $selectedIndex = [int]$choice - 1
        
        if ($selectedIndex -lt 0 -or $selectedIndex -ge $backupFiles.Count) {
            Write-Log "Invalid selection. Exiting." "ERROR"
            exit 1
        }
        
        $BackupFilePath = $backupFiles[$selectedIndex].FullName
    }
    
    if (-not (Test-Path $BackupFilePath)) {
        Write-Log "Backup file not found: $BackupFilePath" "ERROR"
        exit 1
    }
    
    Write-Log "Using backup file: $BackupFilePath" "INFO"
    
    # Get Server if not provided
    if (-not $Server) {
        try {
            $localDC = Get-ADDomainController -Identity $env:COMPUTERNAME -ErrorAction SilentlyContinue
            if ($localDC) {
                $Server = $env:COMPUTERNAME
                Write-Host "Detected local Domain Controller: $Server" -ForegroundColor Green
            } else {
                $Server = Read-Host "Enter the Domain Controller name"
            }
        }
        catch {
            $Server = Read-Host "Enter the Domain Controller name"
        }
    }
    
    Write-Log "Server: $Server" "INFO"
    
    # Validate domain controller
    try {
        $null = Get-ADDomainController -Identity $Server -ErrorAction Stop
        Write-Log "Successfully connected to Domain Controller: $Server" "SUCCESS"
    }
    catch {
        Write-Log "Failed to connect to Domain Controller '$Server': $($_.Exception.Message)" "ERROR"
        exit 1
    }
    
    # Import backup data
    try {
        $backupData = Import-Csv -Path $BackupFilePath -ErrorAction Stop
        Write-Log "Loaded $($backupData.Count) records from backup" "SUCCESS"
    }
    catch {
        Write-Log "Failed to import backup file: $($_.Exception.Message)" "ERROR"
        exit 1
    }
    
    if ($backupData.Count -eq 0) {
        Write-Log "No data found in backup file. Exiting." "WARNING"
        exit 0
    }
    
    # Preview rollback
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "ROLLBACK PREVIEW" -ForegroundColor Cyan
    Write-Host "========================================`n" -ForegroundColor Cyan
    
    $previewData = @()
    $hasUpnChanges = $false
    $hasEmailChanges = $false
    
    foreach ($record in $backupData) {
        try {
            $currentUser = Get-ADUser -Identity $record.SamAccountName -Server $Server -Properties UserPrincipalName, EmailAddress -ErrorAction Stop
            
            # Check if there are actual changes to rollback
            $upnWillChange = $currentUser.UserPrincipalName -ne $record.OldUPN
            $emailWillChange = $currentUser.EmailAddress -ne $record.OldEmail
            
            if ($upnWillChange) { $hasUpnChanges = $true }
            if ($emailWillChange) { $hasEmailChanges = $true }
            
            # Build preview object based on what will actually change
            $previewObj = [PSCustomObject]@{
                SamAccountName = $record.SamAccountName
            }
            
            if ($upnWillChange) {
                $previewObj | Add-Member -NotePropertyName "CurrentUPN" -NotePropertyValue $currentUser.UserPrincipalName
                $previewObj | Add-Member -NotePropertyName "RollbackUPN" -NotePropertyValue $record.OldUPN
            }
            
            if ($emailWillChange) {
                $previewObj | Add-Member -NotePropertyName "CurrentEmail" -NotePropertyValue $currentUser.EmailAddress
                $previewObj | Add-Member -NotePropertyName "RollbackEmail" -NotePropertyValue $record.OldEmail
            }
            
            $previewData += $previewObj
        }
        catch {
            Write-Log "Warning: Could not find user $($record.SamAccountName)" "WARNING"
        }
    }
    
    if ($previewData.Count -eq 0) {
        Write-Log "No users found to rollback. Exiting." "WARNING"
        exit 0
    }
    
    if (-not $hasUpnChanges -and -not $hasEmailChanges) {
        Write-Log "No changes detected - all users already match backup values. Nothing to rollback." "WARNING"
        exit 0
    }
    
    $previewData | Format-Table -AutoSize
    
    # Confirm rollback
    Write-Host "`nAre you sure you want to rollback these changes?" -ForegroundColor Yellow
    $confirmation = Read-Host "Type 'YES' to continue, or anything else to cancel"
    
    if ($confirmation -ne "YES") {
        Write-Log "Rollback cancelled by user" "WARNING"
        exit 0
    }
    
    # Apply rollback
    Write-Log "`nStarting rollback..." "INFO"
    $successCount = 0
    $errorCount = 0
    $i = 0
    
    foreach ($record in $backupData) {
        $i++
        $percentComplete = [math]::Round(($i / $backupData.Count) * 100)
        Write-Progress -Activity "Rolling back changes" -Status "Processing $($record.SamAccountName) ($i of $($backupData.Count))" -PercentComplete $percentComplete
        
        try {
            $updateParams = @{
                Identity = $record.DistinguishedName
                Server = $Server
                UserPrincipalName = $record.OldUPN
            }
            
            if ($record.OldEmail) {
                $updateParams['EmailAddress'] = $record.OldEmail
            }
            
            Set-ADUser @updateParams -ErrorAction Stop
            Write-Log "Successfully rolled back $($record.SamAccountName)" "SUCCESS"
            $successCount++
        }
        catch {
            Write-Log "Failed to rollback $($record.SamAccountName): $($_.Exception.Message)" "ERROR"
            $errorCount++
        }
    }
    
    Write-Progress -Activity "Rolling back changes" -Completed
    
    # Summary
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "SUMMARY" -ForegroundColor Cyan
    Write-Host "========================================`n" -ForegroundColor Cyan
    
    Write-Log "Total users processed: $($backupData.Count)" "INFO"
    Write-Log "Successful rollbacks: $successCount" "SUCCESS"
    Write-Log "Failed rollbacks: $errorCount" $(if ($errorCount -gt 0) { "ERROR" } else { "INFO" })
    
    Write-Log "Log file: $logFile" "INFO"
    Write-Log "=== UPN/Email Rollback Completed ===" "INFO"
    
    exit 0
}

# ============================================
# NORMAL UPDATE MODE
# ============================================

# Interactive prompts if parameters not provided
if (-not $OldSuffix) {
    $OldSuffix = Read-Host "Enter the OLD suffix to replace"
}

if (-not $NewSuffix) {
    $NewSuffix = Read-Host "Enter the NEW suffix"
}

# Get Server first (needed for SearchBase browsing)
if (-not $Server) {
    # Try to detect if running on a DC
    try {
        $localDC = Get-ADDomainController -Identity $env:COMPUTERNAME -ErrorAction SilentlyContinue
        if ($localDC) {
            $Server = $env:COMPUTERNAME
            Write-Host "Detected local Domain Controller: $Server" -ForegroundColor Green
        } else {
            $Server = Read-Host "Enter the Domain Controller name"
        }
    }
    catch {
        $Server = Read-Host "Enter the Domain Controller name"
    }
}

if (-not $SearchBase) {
    Write-Host "`nHow would you like to specify the SearchBase?" -ForegroundColor Cyan
    Write-Host "1. Enter the full Distinguished Name"
    Write-Host "2. Browse/search for an OU"
    $searchChoice = Read-Host "Enter your choice (1-2)"
    
    if ($searchChoice -eq "2") {
        # Get domain root
        try {
            $domain = Get-ADDomain -Server $Server -ErrorAction Stop
            $domainDN = $domain.DistinguishedName
            
            Write-Host "`nSearching for OUs in domain: $($domain.DNSRoot)" -ForegroundColor Green
            Write-Host "Loading OUs (this may take a moment)...`n"
            
            # Get all OUs
            $ous = Get-ADOrganizationalUnit -Filter * -Server $Server -Properties CanonicalName | 
                   Select-Object Name, DistinguishedName, CanonicalName | 
                   Sort-Object CanonicalName
            
            if ($ous.Count -eq 0) {
                Write-Host "No OUs found. Using domain root: $domainDN" -ForegroundColor Yellow
                $SearchBase = $domainDN
            } else {
                # Option to search/filter
                Write-Host "Enter a search term to filter OUs (or press Enter to see all):" -ForegroundColor Cyan
                $searchTerm = Read-Host
                
                if ($searchTerm) {
                    $filteredOUs = $ous | Where-Object { $_.CanonicalName -like "*$searchTerm*" -or $_.Name -like "*$searchTerm*" }
                } else {
                    $filteredOUs = $ous
                }
                
                if ($filteredOUs.Count -eq 0) {
                    Write-Host "No OUs matched your search. Showing all OUs..." -ForegroundColor Yellow
                    $filteredOUs = $ous
                }
                
                # Display OUs with numbers
                Write-Host "`nAvailable OUs:" -ForegroundColor Cyan
                for ($i = 0; $i -lt $filteredOUs.Count; $i++) {
                    Write-Host "$($i + 1). $($filteredOUs[$i].CanonicalName)"
                }
                
                # Add option for domain root
                Write-Host "$($filteredOUs.Count + 1). [Use Domain Root: $domainDN]" -ForegroundColor Yellow
                
                $ouChoice = Read-Host "`nSelect an OU number (1-$($filteredOUs.Count + 1))"
                $ouIndex = [int]$ouChoice - 1
                
                if ($ouIndex -ge 0 -and $ouIndex -lt $filteredOUs.Count) {
                    $SearchBase = $filteredOUs[$ouIndex].DistinguishedName
                    Write-Host "Selected: $($filteredOUs[$ouIndex].CanonicalName)" -ForegroundColor Green
                } elseif ($ouIndex -eq $filteredOUs.Count) {
                    $SearchBase = $domainDN
                    Write-Host "Selected: Domain Root" -ForegroundColor Green
                } else {
                    Write-Error "Invalid selection. Exiting."
                    exit 1
                }
            }
        }
        catch {
            Write-Host "Failed to browse OUs: $($_.Exception.Message)" -ForegroundColor Red
            $SearchBase = Read-Host "Enter the SearchBase OU manually"
        }
    } else {
        $SearchBase = Read-Host "Enter the SearchBase OU Distinguished Name"
    }
}

if (-not $UpdateType) {
    Write-Host "`nWhat would you like to update?"
    Write-Host "1. UPN only"
    Write-Host "2. Email only"
    Write-Host "3. Both UPN and Email"
    $choice = Read-Host "Enter your choice (1-3)"
    
    switch ($choice) {
        "1" { $UpdateType = "UPN" }
        "2" { $UpdateType = "Email" }
        "3" { $UpdateType = "Both" }
        default { 
            Write-Error "Invalid choice. Exiting."
            exit 1
        }
    }
}

# Check if user needs different suffixes for Email (only if updating Both)
$useDifferentEmailSuffix = $false
$OldEmailSuffix = $OldSuffix
$NewEmailSuffix = $NewSuffix

if ($UpdateType -eq "Both") {
    Write-Host "`nDo your Email addresses use a different domain suffix than UPNs?" -ForegroundColor Cyan
    $response = Read-Host "Enter 'yes' if Email domain is different, or press Enter to use the same"
    
    if ($response -eq "yes") {
        $useDifferentEmailSuffix = $true
        $OldEmailSuffix = Read-Host "Enter the OLD Email suffix"
        $NewEmailSuffix = Read-Host "Enter the NEW Email suffix"
    }
}

Write-Log "=== UPN/Email Update Script Started ===" "INFO"
Write-Log "Old UPN Suffix: $OldSuffix" "INFO"
Write-Log "New UPN Suffix: $NewSuffix" "INFO"
if ($useDifferentEmailSuffix) {
    Write-Log "Old Email Suffix: $OldEmailSuffix" "INFO"
    Write-Log "New Email Suffix: $NewEmailSuffix" "INFO"
}
Write-Log "SearchBase: $SearchBase" "INFO"
Write-Log "Server: $Server" "INFO"
Write-Log "Update Type: $UpdateType" "INFO"

# Validate domain controller
try {
    $dc = Get-ADDomainController -Identity $Server -ErrorAction Stop
    Write-Log "Successfully connected to Domain Controller: $Server" "SUCCESS"
}
catch {
    Write-Log "Failed to connect to Domain Controller '$Server': $($_.Exception.Message)" "ERROR"
    exit 1
}

# Validate SearchBase
try {
    $null = Get-ADObject -Identity $SearchBase -Server $Server -ErrorAction Stop
    Write-Log "SearchBase validated: $SearchBase" "SUCCESS"
}
catch {
    Write-Log "Invalid SearchBase '$SearchBase': $($_.Exception.Message)" "ERROR"
    exit 1
}

# Get users
Write-Log "Retrieving users from $SearchBase..." "INFO"
try {
    $users = Get-ADUser -SearchBase $SearchBase -Filter * -Server $Server -Properties UserPrincipalName, EmailAddress, DistinguishedName, proxyAddresses -ErrorAction Stop
    Write-Log "Found $($users.Count) users" "SUCCESS"
}
catch {
    Write-Log "Failed to retrieve users: $($_.Exception.Message)" "ERROR"
    exit 1
}

if ($users.Count -eq 0) {
    Write-Log "No users found in the specified SearchBase. Exiting." "WARNING"
    exit 0
}

# Filter users that need updates
$usersToUpdate = $users | Where-Object {
    ($UpdateType -in @("UPN", "Both") -and $_.UserPrincipalName -like "*$OldSuffix") -or
    ($UpdateType -in @("Email", "Both") -and $_.EmailAddress -like "*$OldEmailSuffix")
}

if ($usersToUpdate.Count -eq 0) {
    $suffixMsg = if ($useDifferentEmailSuffix) { "UPN suffix '$OldSuffix' or Email suffix '$OldEmailSuffix'" } else { "'$OldSuffix'" }
    Write-Log "No users found with suffix $suffixMsg. Nothing to update." "WARNING"
    exit 0
}

Write-Log "Found $($usersToUpdate.Count) users that need updates" "INFO"

# Create backup
$backupData = $usersToUpdate | Select-Object @{N='SamAccountName';E={$_.SamAccountName}},
                                               @{N='DistinguishedName';E={$_.DistinguishedName}},
                                               @{N='OldUPN';E={$_.UserPrincipalName}},
                                               @{N='OldEmail';E={$_.EmailAddress}}

$backupData | Export-Csv -Path $backupFile -NoTypeInformation
Write-Log "Backup created: $backupFile" "SUCCESS"

# Preview changes
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "PREVIEW OF CHANGES" -ForegroundColor Cyan
Write-Host "========================================`n" -ForegroundColor Cyan

$previewData = @()
foreach ($user in $usersToUpdate) {
    $newUpn = if ($UpdateType -in @("UPN", "Both")) { 
        $user.UserPrincipalName.Replace($OldSuffix, $NewSuffix) 
    } else { 
        $user.UserPrincipalName 
    }
    
    $newEmail = if ($UpdateType -in @("Email", "Both")) { 
        if ($user.EmailAddress) {
            $user.EmailAddress.Replace($OldEmailSuffix, $NewEmailSuffix)
        } else {
            # If no email exists, create one from UPN but with email suffix
            if ($useDifferentEmailSuffix) {
                $user.UserPrincipalName.Replace($OldSuffix, $NewEmailSuffix)
            } else {
                $user.UserPrincipalName.Replace($OldSuffix, $NewSuffix)
            }
        }
    } else { 
        $user.EmailAddress 
    }
    
    # Build preview object based on UpdateType
    $previewObj = [PSCustomObject]@{
        SamAccountName = $user.SamAccountName
    }
    
    if ($UpdateType -in @("UPN", "Both")) {
        $previewObj | Add-Member -NotePropertyName "CurrentUPN" -NotePropertyValue $user.UserPrincipalName
        $previewObj | Add-Member -NotePropertyName "NewUPN" -NotePropertyValue $newUpn
    }
    
    if ($UpdateType -in @("Email", "Both")) {
        $previewObj | Add-Member -NotePropertyName "CurrentEmail" -NotePropertyValue $user.EmailAddress
        $previewObj | Add-Member -NotePropertyName "NewEmail" -NotePropertyValue $newEmail
    }
    
    $previewData += $previewObj
}

$previewData | Format-Table -AutoSize

# Confirm before proceeding
Write-Host "`nAre you sure you want to proceed with these changes?" -ForegroundColor Yellow
$confirmation = Read-Host "Type 'YES' to continue, or anything else to cancel"

if ($confirmation -ne "YES") {
    Write-Log "Operation cancelled by user" "WARNING"
    exit 0
}

# Apply changes
Write-Log "`nStarting updates..." "INFO"
$successCount = 0
$errorCount = 0
$i = 0

foreach ($user in $usersToUpdate) {
    $i++
    $percentComplete = [math]::Round(($i / $usersToUpdate.Count) * 100)
    Write-Progress -Activity "Updating users" -Status "Processing $($user.SamAccountName) ($i of $($usersToUpdate.Count))" -PercentComplete $percentComplete
    
    try {
        $updateParams = @{
            Identity = $user.DistinguishedName
            Server = $Server
        }
        
        if ($UpdateType -in @("UPN", "Both")) {
            $newUpn = $user.UserPrincipalName.Replace($OldSuffix, $NewSuffix)
            $updateParams['UserPrincipalName'] = $newUpn
        }
        
        if ($UpdateType -in @("Email", "Both")) {
            if ($user.EmailAddress) {
                $newEmail = $user.EmailAddress.Replace($OldEmailSuffix, $NewEmailSuffix)
            } else {
                # If no email exists, create one from UPN but with email suffix
                if ($useDifferentEmailSuffix) {
                    $newEmail = $user.UserPrincipalName.Replace($OldSuffix, $NewEmailSuffix)
                } else {
                    $newEmail = $user.UserPrincipalName.Replace($OldSuffix, $NewSuffix)
                }
            }
            $updateParams['EmailAddress'] = $newEmail
            
            # Handle proxyAddresses - remove old SMTP addresses and add new ones
            if ($user.proxyAddresses) {
                $oldPrimarySMTP = "SMTP:" + $user.EmailAddress
                $newPrimarySMTP = "SMTP:" + $newEmail
                
                # Filter out old proxy addresses with the old email suffix
                $updatedProxyAddresses = @()
                $removedAddresses = @()
                
                foreach ($proxy in $user.proxyAddresses) {
                    # Keep addresses that don't match the old email suffix
                    if ($proxy -like "smtp:*$OldEmailSuffix" -or $proxy -like "SMTP:*$OldEmailSuffix") {
                        $removedAddresses += $proxy
                    } else {
                        $updatedProxyAddresses += $proxy
                    }
                }
                
                # Add the new primary SMTP address if not already present
                if ($updatedProxyAddresses -notcontains $newPrimarySMTP) {
                    $updatedProxyAddresses += $newPrimarySMTP
                }
                
                # Update proxyAddresses
                if ($updatedProxyAddresses.Count -gt 0) {
                    $updateParams['Replace'] = @{proxyAddresses = $updatedProxyAddresses}
                }
                
                if ($removedAddresses.Count -gt 0) {
                    Write-Log "  Removing old proxy addresses: $($removedAddresses -join ', ')" "INFO"
                }
            }
        }
        
        Set-ADUser @updateParams -ErrorAction Stop
        Write-Log "Successfully updated $($user.SamAccountName)" "SUCCESS"
        $successCount++
    }
    catch {
        Write-Log "Failed to update $($user.SamAccountName): $($_.Exception.Message)" "ERROR"
        $errorCount++
    }
}

Write-Progress -Activity "Updating users" -Completed

# Summary
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "SUMMARY" -ForegroundColor Cyan
Write-Host "========================================`n" -ForegroundColor Cyan

Write-Log "Total users processed: $($usersToUpdate.Count)" "INFO"
Write-Log "Successful updates: $successCount" "SUCCESS"
Write-Log "Failed updates: $errorCount" $(if ($errorCount -gt 0) { "ERROR" } else { "INFO" })

Write-Log "Log file: $logFile" "INFO"
Write-Log "Backup file: $backupFile" "INFO"
Write-Log "=== UPN/Email Update Script Completed ===" "INFO"
