$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class SBNvmeSmart
{
    private const uint IOCTL_STORAGE_QUERY_PROPERTY = 0x002D1400;
    private const int StorageDeviceProtocolSpecificProperty = 49;
    private const int PropertyStandardQuery = 0;
    private const int ProtocolTypeNvme = 3;
    private const int NVMeDataTypeLogPage = 2;
    private const int NVME_LOG_PAGE_HEALTH_INFO = 2;
    private const int ProtocolSpecificSize = 40;
    private const int SmartLogSize = 512;
    private const int BufferSize = 8 + ProtocolSpecificSize + SmartLogSize;
    private const uint GENERIC_READ = 0x80000000;

    [DllImport("user32.dll")]
    private static extern bool ShowScrollBar(IntPtr hWnd, int wBar, bool bShow);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

    public static void HideHorizontalScrollBar(IntPtr handle)
    {
        ShowScrollBar(handle, 0, false);
    }

    public static void SetAppUserModelId(string appID)
    {
        SetCurrentProcessExplicitAppUserModelID(appID);
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(
        string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        IntPtr lpSecurityAttributes, uint dwCreationDisposition,
        uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool DeviceIoControl(
        SafeFileHandle hDevice, uint dwIoControlCode,
        IntPtr lpInBuffer, int nInBufferSize,
        IntPtr lpOutBuffer, int nOutBufferSize,
        out int lpBytesReturned, IntPtr lpOverlapped);

    private static decimal? QueryLifetimeBytesWritten(int diskNumber, uint access)
    {
        string path = @"\\.\PhysicalDrive" + diskNumber.ToString();
        using (SafeFileHandle handle = CreateFile(path, access, 3, IntPtr.Zero, 3, 0, IntPtr.Zero))
        {
            if (handle == null || handle.IsInvalid) return null;
            IntPtr buffer = Marshal.AllocHGlobal(BufferSize);
            try
            {
                for (int i = 0; i < BufferSize; i++) Marshal.WriteByte(buffer, i, 0);
                Marshal.WriteInt32(buffer, 0, StorageDeviceProtocolSpecificProperty);
                Marshal.WriteInt32(buffer, 4, PropertyStandardQuery);
                Marshal.WriteInt32(buffer, 8, ProtocolTypeNvme);
                Marshal.WriteInt32(buffer, 12, NVMeDataTypeLogPage);
                Marshal.WriteInt32(buffer, 16, NVME_LOG_PAGE_HEALTH_INFO);
                Marshal.WriteInt32(buffer, 20, 0);
                Marshal.WriteInt32(buffer, 24, ProtocolSpecificSize);
                Marshal.WriteInt32(buffer, 28, SmartLogSize);

                int returned;
                if (!DeviceIoControl(handle, IOCTL_STORAGE_QUERY_PROPERTY,
                    buffer, BufferSize, buffer, BufferSize, out returned, IntPtr.Zero)) return null;
                if (returned < 48 + 64) return null;

                int protocolOffset = 8;
                int dataOffset = Marshal.ReadInt32(buffer, protocolOffset + 16);
                int dataLength = Marshal.ReadInt32(buffer, protocolOffset + 20);
                if (dataOffset < ProtocolSpecificSize || dataLength < SmartLogSize) return null;
                int smartOffset = protocolOffset + dataOffset;
                if (smartOffset < 0 || smartOffset + 64 > returned) return null;

                byte[] written = new byte[16];
                Marshal.Copy(IntPtr.Add(buffer, smartOffset + 48), written, 0, 16);
                ulong low = BitConverter.ToUInt64(written, 0);
                ulong high = BitConverter.ToUInt64(written, 8);
                if (high != 0) return null;
                return ((decimal)low) * 512000m;
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }
        }
    }

    public static decimal? GetLifetimeBytesWritten(int diskNumber)
    {
        decimal? value = QueryLifetimeBytesWritten(diskNumber, 0);
        if (value.HasValue) return value;
        return QueryLifetimeBytesWritten(diskNumber, GENERIC_READ);
    }
}
'@

[System.Windows.Forms.Application]::EnableVisualStyles()
[SBNvmeSmart]::SetAppUserModelId("ShrimpBrime.SBTBWTracker")

$script:Version = "0.15 Preview"
$script:SessionCards = @{}
$script:TotalSessionCard = $null
$script:DriveGridCollapsed = $false
$script:DriveGridCollapseDelta = 305
$script:SessionRunning = $false
$script:SessionStart = $null
$script:SessionStop = $null
$script:SelectedIndexes = @()
$script:States = @{}
$script:LastPoll = $null
$script:LifetimeSnapshots = @{}
$script:TwoFiftyGB = [decimal]250000000000
$script:FiveHundredGB = [decimal]500000000000
$script:OneTB = [decimal]1000000000000

$script:Bg = [System.Drawing.Color]::FromArgb(6, 15, 23)
$script:Panel = [System.Drawing.Color]::FromArgb(18, 35, 50)
$script:Panel2 = [System.Drawing.Color]::FromArgb(10, 24, 35)
$script:Accent = [System.Drawing.Color]::FromArgb(39, 224, 207)
$script:Text = [System.Drawing.Color]::FromArgb(230, 242, 250)
$script:Muted = [System.Drawing.Color]::FromArgb(163, 192, 212)
$script:Gold = [System.Drawing.Color]::FromArgb(244, 196, 48)
$script:Orange = [System.Drawing.Color]::FromArgb(237, 117, 64)
$script:Red = [System.Drawing.Color]::FromArgb(255, 75, 75)
$script:VisualTheme = "Default"
$script:SavedHue = 170
$script:FontFamily = "Segoe UI"
$script:SettingsFolder = Join-Path $env:LOCALAPPDATA "ShrimpBrime\SB_TBW_Tracker"
$script:SettingsFile = Join-Path $script:SettingsFolder "visuals.json"

function Convert-HueToColor {
    param([double]$Hue, [double]$Saturation = 0.82, [double]$Brightness = 0.88)
    $h = (($Hue % 360) + 360) % 360
    $c = $Brightness * $Saturation
    $x = $c * (1 - [Math]::Abs((($h / 60) % 2) - 1))
    $m = $Brightness - $c
    $r = 0.0; $g = 0.0; $b = 0.0
    if ($h -lt 60) { $r=$c; $g=$x } elseif ($h -lt 120) { $r=$x; $g=$c } elseif ($h -lt 180) { $g=$c; $b=$x } elseif ($h -lt 240) { $g=$x; $b=$c } elseif ($h -lt 300) { $r=$x; $b=$c } else { $r=$c; $b=$x }
    return [System.Drawing.Color]::FromArgb([int](255*($r+$m)),[int](255*($g+$m)),[int](255*($b+$m)))
}

function Set-ThemePalette {
    param([string]$Mode = "Default", [int]$Hue = 170)
    if ([string]::IsNullOrWhiteSpace($Mode) -or $Mode -notin @("Default","Black","Charcoal","Light")) { $Mode = "Default" }
    if ($Hue -lt 0 -or $Hue -gt 359) { $Hue = 170 }
    $script:VisualTheme = $Mode
    $script:Accent = Convert-HueToColor $Hue
    $script:Bg=[Drawing.Color]::FromArgb(6,15,23)
    $script:Panel=[Drawing.Color]::FromArgb(18,35,50)
    $script:Panel2=[Drawing.Color]::FromArgb(10,24,35)
    $script:Text=[Drawing.Color]::FromArgb(230,242,250)
    $script:Muted=[Drawing.Color]::FromArgb(163,192,212)
    switch ($Mode) {
        "Black" { $script:Bg=[Drawing.Color]::Black; $script:Panel=[Drawing.Color]::FromArgb(19,27,35); $script:Panel2=[Drawing.Color]::FromArgb(7,13,18); $script:Text=[Drawing.Color]::FromArgb(235,242,248); $script:Muted=[Drawing.Color]::FromArgb(165,187,205) }
        "Charcoal" { $script:Bg=[Drawing.Color]::FromArgb(31,32,35); $script:Panel=[Drawing.Color]::FromArgb(47,49,54); $script:Panel2=[Drawing.Color]::FromArgb(37,39,43); $script:Text=[Drawing.Color]::FromArgb(241,241,243); $script:Muted=[Drawing.Color]::FromArgb(188,190,196) }
        "Light" { $script:Bg=[Drawing.Color]::FromArgb(244,246,248); $script:Panel=[Drawing.Color]::White; $script:Panel2=[Drawing.Color]::FromArgb(232,236,240); $script:Text=[Drawing.Color]::FromArgb(27,38,48); $script:Muted=[Drawing.Color]::FromArgb(76,95,112) }
        default { }
    }
}

function Get-CurrentAccentHue {
    if ($script:accentSlider -and $script:accentSlider.Value -ge 0 -and $script:accentSlider.Value -le 359) {
        return [int]$script:accentSlider.Value
    }
    if ($null -ne $script:SavedHue -and [int]$script:SavedHue -ge 0 -and [int]$script:SavedHue -le 359) {
        return [int]$script:SavedHue
    }
    return 170
}

function Apply-VisualTheme {
    # Rebuild the complete palette before every application. This prevents a
    # partially loaded or stale visual setting from passing a null Color into
    # a WinForms BackColor/ForeColor property.
    Set-ThemePalette -Mode $script:VisualTheme -Hue (Get-CurrentAccentHue)
    $form.BackColor=$script:Bg; $form.ForeColor=$script:Text
    $title.ForeColor=$script:Accent; $subtitle.ForeColor=$script:Muted
    $driveGrid.BackgroundColor=$script:Panel2
    $driveGrid.ColumnHeadersDefaultCellStyle.BackColor=$script:Panel; $driveGrid.ColumnHeadersDefaultCellStyle.ForeColor=$script:Text
    $driveGrid.DefaultCellStyle.BackColor=$script:Panel2; $driveGrid.DefaultCellStyle.ForeColor=$script:Text
    $driveGrid.DefaultCellStyle.SelectionBackColor=$script:Panel; $driveGrid.DefaultCellStyle.SelectionForeColor=$script:Text
    $summaryPanel.BackColor=$script:Panel
    if ($sessionTrackerPanel) { $sessionTrackerPanel.BackColor=$script:Bg }
    if ($sessionTrackerTitle) { $sessionTrackerTitle.ForeColor=$script:Muted }
    foreach ($entry in $script:SessionCards.Values) {
        $entry.Panel.BackColor = $script:Panel
        $entry.Name.ForeColor = $script:Text
        $entry.Written.ForeColor = $script:Gold
        $entry.Read.ForeColor = $script:Muted
        $entry.Rate.ForeColor = $script:Accent
        foreach ($button in @($entry.Start, $entry.Stop)) {
            if ($button) { $button.BackColor=$script:Bg; $button.ForeColor=$script:Text; $button.FlatAppearance.BorderColor=$script:Accent }
        }
    }
    if ($script:TotalSessionCard) {
        $script:TotalSessionCard.Panel.BackColor = $script:Panel
        $script:TotalSessionCard.Name.ForeColor = $script:Text
        $script:TotalSessionCard.Written.ForeColor = $script:Gold
        $script:TotalSessionCard.Read.ForeColor = $script:Muted
        $script:TotalSessionCard.Rate.ForeColor = $script:Accent
        if ($script:TotalSessionCard.Caption) { $script:TotalSessionCard.Caption.ForeColor = $script:Accent }
    }
    foreach($control in $form.Controls) { if($control -is [Windows.Forms.Button]) { $control.BackColor=$script:Bg; $control.ForeColor=$script:Text; $control.FlatAppearance.BorderColor=$script:Accent } }
    foreach($control in $summaryPanel.Controls) {
        if($control -is [Windows.Forms.Label] -and
           $control -ne $totalValue -and
           $control -ne $readTotalValue -and
           $control -ne $elapsedValue -and
           $control -ne $sessionValue -and
           $control -ne $warningLabel) {
            $control.ForeColor=$script:Muted
        }
    }
    $startButton.BackColor=[Drawing.Color]::FromArgb(16,82,74)
    $title.Font=[Drawing.Font]::new($script:FontFamily,19,[Drawing.FontStyle]::Bold)
    $form.Font=[Drawing.Font]::new($script:FontFamily,9)
    $applyFont = $null
    $applyFont = {
        param($parent)
        foreach($child in $parent.Controls){
            if($child -ne $title -and $child.Font){ try{$child.Font=[Drawing.Font]::new($script:FontFamily,$child.Font.Size,$child.Font.Style)}catch{} }
            if($child.Controls.Count -gt 0){ & $applyFont $child }
        }
    }
    & $applyFont $form
    $form.Invalidate($true)
}

function Save-VisualSettings {
    [IO.Directory]::CreateDirectory($script:SettingsFolder) | Out-Null
    $hue=if($script:accentSlider){$script:accentSlider.Value}elseif($script:SavedHue -ne $null){$script:SavedHue}else{170}
    @{ Theme=$script:VisualTheme; Hue=$hue; Font=$script:FontFamily } | ConvertTo-Json | Set-Content -LiteralPath $script:SettingsFile -Encoding UTF8
}

function Load-VisualSettings {
    if(-not (Test-Path -LiteralPath $script:SettingsFile)) { return }
    try { $saved=Get-Content -LiteralPath $script:SettingsFile -Raw | ConvertFrom-Json; if($saved.Font){$script:FontFamily=[string]$saved.Font}; Set-ThemePalette -Mode ([string]$saved.Theme) -Hue ([int]$saved.Hue); $script:SavedHue=[int]$saved.Hue } catch { }
}

function Format-Bytes {
    param([decimal]$Bytes)
    if ($Bytes -ge 1000000000000) { return ("{0:N3} TB" -f ($Bytes / 1000000000000)) }
    if ($Bytes -ge 1000000000) { return ("{0:N2} GB" -f ($Bytes / 1000000000)) }
    if ($Bytes -ge 1000000) { return ("{0:N2} MB" -f ($Bytes / 1000000)) }
    if ($Bytes -ge 1000) { return ("{0:N2} KB" -f ($Bytes / 1000)) }
    return ("{0:N0} B" -f $Bytes)
}

function Format-Rate {
    param([decimal]$BytesPerSecond)
    return ((Format-Bytes $BytesPerSecond) + "/s")
}

function New-FlatButton {
    param(
        [string]$Text,
        [int]$X,
        [int]$Y,
        [int]$W = 105,
        [int]$H = 32
    )
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.Location = New-Object System.Drawing.Point($X, $Y)
    $button.Size = New-Object System.Drawing.Size($W, $H)
    $button.FlatStyle = "Flat"
    $button.FlatAppearance.BorderColor = $script:Accent
    $button.FlatAppearance.BorderSize = 1
    $button.BackColor = $script:Bg
    $button.ForeColor = $script:Text
    $button.Font = New-Object System.Drawing.Font("Segoe UI", 9)
    $button.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $button
}

function Get-VolumeTextForDisk {
    param($Disk)
    [string[]]$letters = @()
    try {
        $partitions = @(Get-CimAssociatedInstance -InputObject $Disk -Association Win32_DiskDriveToDiskPartition -ErrorAction Stop)
        foreach ($partition in $partitions) {
            $volumes = @(Get-CimAssociatedInstance -InputObject $partition -Association Win32_LogicalDiskToPartition -ErrorAction SilentlyContinue)
            foreach ($volume in $volumes) {
                if ($volume.DeviceID) { $letters += [string]$volume.DeviceID }
            }
        }
    } catch { }
    if ($letters.Count -eq 0) { return "No mounted volume" }
    return (($letters | Sort-Object -Unique) -join ", ")
}

function Get-DiskInventory {
    [object[]]$items = @()
    $disks = @(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | Sort-Object Index)
    foreach ($disk in $disks) {
        $size = if ($disk.Size) { Format-Bytes ([decimal]$disk.Size) } else { "N/A" }
        $lifeBytes = $null
        try { $lifeBytes = [SBNvmeSmart]::GetLifetimeBytesWritten([int]$disk.Index) } catch { $lifeBytes = $null }
        $lifeText = if ($null -ne $lifeBytes) { Format-Bytes ([decimal]$lifeBytes) } else { "N/A" }
        $items += [pscustomobject]@{
            Index = [int]$disk.Index
            Model = ([string]$disk.Model).Trim()
            Volumes = Get-VolumeTextForDisk $disk
            Size = $size
            LifeBytes = $lifeBytes
            LifeText = $lifeText
        }
    }
    return $items
}

function Get-RawDiskCounters {
    $result = @{}
    try {
        $counters = @(Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk -ErrorAction Stop)
        foreach ($counter in $counters) {
            if ([string]$counter.Name -match '^(\d+)') {
                $index = [int]$Matches[1]
                $result[$index] = [pscustomobject]@{
                    Write = [decimal]$counter.DiskWriteBytesPersec
                    Read = [decimal]$counter.DiskReadBytesPersec
                }
            }
        }
    } catch { }
    return $result
}

function Set-Status {
    param([string]$Text, [System.Drawing.Color]$Color = $script:Accent)
    $statusLabel.Text = $Text
    $statusLabel.ForeColor = $Color
}

function Invoke-SafeUiAction {
    param(
        [scriptblock]$Action,
        [string]$Context = "performing that action"
    )
    try {
        & $Action
    } catch {
        $pollTimer.Stop()
        $script:SessionRunning = $false
        $message = "SB TBW Tracker encountered an error while $Context.`r`n`r`n$($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show(
            $message,
            "SB TBW Tracker",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
        if ($statusLabel) { Set-Status "Operation stopped safely - $($_.Exception.Message)" $script:Red }
    }
}

function Refresh-DriveGrid {
    if ($script:SessionRunning) { return }
    $driveGrid.Rows.Clear()
    Clear-SessionTrackers
    $script:LifetimeSnapshots = @{}
    $inventory = @(Get-DiskInventory)
    $available = Get-RawDiskCounters
    foreach ($disk in $inventory) {
        $row = $driveGrid.Rows.Add()
        $driveGrid.Rows[$row].Cells[0].Value = $true
        $driveGrid.Rows[$row].Cells[1].Value = "Physical disk $($disk.Index)"
        $driveGrid.Rows[$row].Cells[2].Value = $disk.Model
        $driveGrid.Rows[$row].Cells[3].Value = $disk.Volumes
        $driveGrid.Rows[$row].Cells[4].Value = $disk.Size
        $driveGrid.Rows[$row].Cells[5].Value = $disk.LifeText
        $driveGrid.Rows[$row].Cells[6].Value = "0 B"
        $driveGrid.Rows[$row].Cells[7].Value = "0 B"
        $driveGrid.Rows[$row].Cells[8].Value = "0 B/s"
        $driveGrid.Rows[$row].Cells[9].Value = if ($available.ContainsKey($disk.Index)) { "Ready" } else { "Counter N/A" }
        $driveGrid.Rows[$row].Tag = $disk.Index
        $script:LifetimeSnapshots[[int]$disk.Index] = $disk.LifeBytes
    }
    if ($inventory.Count -eq 0) {
        Set-Status "No physical drives detected" $script:Red
    } elseif ($available.Count -eq 0) {
        Set-Status "Physical-disk read/write counters are unavailable" $script:Orange
    } else {
        Set-Status "$($inventory.Count) physical drive(s) detected - Ready"
    }
    Rebuild-SessionTrackers
}

function Clear-SessionTrackers {
    if ($sessionTrackerPanel) { $sessionTrackerPanel.Controls.Clear() }
    $script:SessionCards = @{}
    $script:TotalSessionCard = $null
}

function New-SessionTrackerCard {
    param([int]$Index, [string]$Model, [bool]$IsTotal = $false)
    $card = New-Object System.Windows.Forms.Panel
    $card.Size = New-Object System.Drawing.Size(210, 122)
    $card.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 0)
    $card.BackColor = $script:Panel

    $name = New-Object System.Windows.Forms.Label
    if ($IsTotal) {
        $name.Text = "ALL SELECTED DRIVES"
    } else {
        if ($Model.Length -gt 20) { $Model = $Model.Substring(0, 19) + "..." }
        $name.Text = "DISK $Index  |  $Model"
    }
    $name.SetBounds(10, 8, 190, 18)
    $name.Font = New-Object System.Drawing.Font($script:FontFamily, 8, [System.Drawing.FontStyle]::Bold)
    $name.ForeColor = $script:Text
    $card.Controls.Add($name)

    $written = New-Object System.Windows.Forms.Label
    $written.Text = "WRITTEN  0 B"
    $written.SetBounds(10, 31, 190, 25)
    $written.Font = New-Object System.Drawing.Font($script:FontFamily, 12, [System.Drawing.FontStyle]::Bold)
    $written.ForeColor = $script:Gold
    $card.Controls.Add($written)

    $read = New-Object System.Windows.Forms.Label
    $read.Text = "READ  0 B"
    $read.SetBounds(10, 59, 96, 18)
    $read.ForeColor = $script:Muted
    $card.Controls.Add($read)

    $rate = New-Object System.Windows.Forms.Label
    $rate.Text = "RATE  0 B/s"
    $rate.SetBounds(108, 59, 92, 18)
    $rate.TextAlign = "TopRight"
    $rate.ForeColor = $script:Accent
    $card.Controls.Add($rate)

    $start = $null
    $stop = $null
    $totalCaption = $null
    if ($IsTotal) {
        $totalCaption = New-Object System.Windows.Forms.Label
        $totalCaption.Text = "COMBINED SESSION TBW"
        $totalCaption.SetBounds(10, 88, 190, 25)
        $totalCaption.TextAlign = "MiddleCenter"
        $totalCaption.BorderStyle = "FixedSingle"
        $totalCaption.ForeColor = $script:Accent
        $card.Controls.Add($totalCaption)
    } else {
        $start = New-FlatButton "TRACK" 10 86 90 27
        $start.Tag = $Index
        $start.Add_Click({ Invoke-SafeUiAction { Start-DriveSession ([int]$this.Tag) } "starting an individual drive tracker" })
        $card.Controls.Add($start)

        $stop = New-FlatButton "STOP" 110 86 90 27
        $stop.Tag = $Index
        $stop.Enabled = $false
        $stop.Add_Click({ Invoke-SafeUiAction { Stop-DriveSession ([int]$this.Tag) } "stopping an individual drive tracker" })
        $card.Controls.Add($stop)
    }

    return @{
        Panel = $card
        Name = $name
        Written = $written
        Read = $read
        Rate = $rate
        Start = $start
        Stop = $stop
        Caption = $totalCaption
    }
}

function Rebuild-SessionTrackers {
    Clear-SessionTrackers
    foreach ($row in $driveGrid.Rows) {
        if ($row.IsNewRow) { continue }
        $index = [int]$row.Tag
        $entry = New-SessionTrackerCard -Index $index -Model ([string]$row.Cells[2].Value)
        $sessionTrackerPanel.Controls.Add($entry.Panel)
        $script:SessionCards[$index] = $entry
    }
    $script:TotalSessionCard = New-SessionTrackerCard -Index -1 -Model "" -IsTotal $true
    $sessionTrackerPanel.Controls.Add($script:TotalSessionCard.Panel)
    Update-SessionCardLayout
    Update-SessionTrackers
}

function Update-SessionCardLayout {
    if (-not $sessionTrackerPanel) { return }
    $entries = @($script:SessionCards.Values)
    if ($script:TotalSessionCard) { $entries += $script:TotalSessionCard }
    $count = $entries.Count
    if ($count -le 0) { return }

    # Fit as many as five cards across the visible row. Larger arrays continue
    # horizontally with AutoScroll; wider windows give every card more room.
    $visibleSlots = [Math]::Min(5, $count)
    $available = [Math]::Max(180, $sessionTrackerPanel.ClientSize.Width - (($visibleSlots - 1) * 10) - 4)
    $cardWidth = [int][Math]::Floor($available / $visibleSlots)
    $cardWidth = [Math]::Max(180, [Math]::Min(310, $cardWidth))

    foreach ($entry in $entries) {
        $entry.Panel.Width = $cardWidth
        $entry.Name.Width = $cardWidth - 20
        $entry.Written.Width = $cardWidth - 20
        $half = [int][Math]::Floor(($cardWidth - 30) / 2)
        $entry.Read.Width = $half
        $entry.Rate.Left = 20 + $half
        $entry.Rate.Width = $half
        if ($entry.Start -and $entry.Stop) {
            $entry.Start.Width = $half
            $entry.Stop.Left = 20 + $half
            $entry.Stop.Width = $half
        }
        if ($entry.Caption) { $entry.Caption.Width = $cardWidth - 20 }
    }

    if ($sessionTrackerPanel.IsHandleCreated) {
        [SBNvmeSmart]::HideHorizontalScrollBar($sessionTrackerPanel.Handle)
    }
}

function Test-AnyDriveRunning {
    foreach ($state in $script:States.Values) { if ($state.Running) { return $true } }
    return $false
}

function Update-TrackingControls {
    $anyRunning = Test-AnyDriveRunning
    $script:SessionRunning = $anyRunning
    $startButton.Enabled = -not $anyRunning
    $stopButton.Enabled = $anyRunning
    $refreshButton.Enabled = -not $anyRunning
    $tbwRefreshButton.Enabled = -not $anyRunning
    $resetButton.Enabled = (-not $anyRunning) -and ($script:States.Count -gt 0)
    $saveButton.Enabled = (-not $anyRunning) -and ($script:States.Count -gt 0)
    foreach ($index in $script:SessionCards.Keys) {
        $entry = $script:SessionCards[$index]
        $running = $script:States.ContainsKey([int]$index) -and $script:States[[int]$index].Running
        $entry.Start.Enabled = -not $running
        $entry.Stop.Enabled = $running
    }
}

function Update-SessionTrackers {
    [decimal]$totalBytes = 0
    [decimal]$totalRead = 0
    [decimal]$totalRate = 0
    foreach ($index in $script:SessionCards.Keys) {
        $entry = $script:SessionCards[$index]
        if ($script:States.ContainsKey([int]$index)) {
            $state = $script:States[[int]$index]
            $entry.Written.Text = "WRITTEN  $(Format-Bytes ([decimal]$state.SessionBytes))"
            $entry.Read.Text = "READ  $(Format-Bytes ([decimal]$state.SessionRead))"
            $entry.Rate.Text = "RATE  $(Format-Rate ([decimal]$state.LiveRate))"
            $totalBytes += [decimal]$state.SessionBytes
            $totalRead += [decimal]$state.SessionRead
            if ($state.Running) { $totalRate += [decimal]$state.LiveRate }
        } else {
            $entry.Written.Text = "WRITTEN  0 B"
            $entry.Read.Text = "READ  0 B"
            $entry.Rate.Text = "RATE  0 B/s"
        }
    }
    if ($script:TotalSessionCard) {
        $script:TotalSessionCard.Written.Text = "WRITTEN  $(Format-Bytes $totalBytes)"
        $script:TotalSessionCard.Read.Text = "READ  $(Format-Bytes $totalRead)"
        $script:TotalSessionCard.Rate.Text = "RATE  $(Format-Rate $totalRate)"
    }
    Update-TrackingControls
}

function Refresh-LifetimeTBW {
    [string[]]$changes = @()
    $supported = 0
    foreach ($row in $driveGrid.Rows) {
        if ($row.IsNewRow) { continue }
        $index = [int]$row.Tag
        $previous = $null
        if ($script:LifetimeSnapshots.ContainsKey($index)) { $previous = $script:LifetimeSnapshots[$index] }
        $current = $null
        try { $current = [SBNvmeSmart]::GetLifetimeBytesWritten($index) } catch { $current = $null }
        if ($null -eq $current) {
            $row.Cells[5].Value = "N/A"
            $script:LifetimeSnapshots[$index] = $null
            continue
        }
        $supported++
        $current = [decimal]$current
        $row.Cells[5].Value = Format-Bytes $current
        if ($null -ne $previous) {
            $delta = $current - [decimal]$previous
            if ($delta -ge 0) {
                $changes += "Disk $index +$(Format-Bytes $delta)"
            } else {
                $changes += "Disk $index counter changed"
            }
        }
        $script:LifetimeSnapshots[$index] = $current
    }
    if ($changes.Count -gt 0) {
        Set-Status ("DRIVE LIFE TBW REFRESHED - " + ($changes -join " | "))
        [System.Windows.Forms.MessageBox]::Show(
            "Drive-life TBW change since the previous refresh or app-load baseline:`r`n`r`n$($changes -join "`r`n")",
            "SB TBW Tracker - Lifetime TBW Refreshed",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    } elseif ($supported -gt 0) {
        Set-Status "DRIVE LIFE TBW REFRESHED - New baseline recorded"
    } else {
        Set-Status "No supported NVMe lifetime-write counters were available" $script:Orange
    }
}

function Update-Summary {
    $total = [decimal]0
    $totalRead = [decimal]0
    foreach ($index in $script:SelectedIndexes) {
        if ($script:States.ContainsKey($index)) { $total += [decimal]$script:States[$index].SessionBytes; $totalRead += [decimal]$script:States[$index].SessionRead }
    }
    $totalValue.Text = Format-Bytes $total
    $readTotalValue.Text = Format-Bytes $totalRead
    $percent = [Math]::Min(100, [double](($total / $script:OneTB) * 100))
    $tbProgress.Value = [int][Math]::Round($percent)
    $tbValue.Text = ("{0:N2}% of 1 TB" -f $percent)
    if ($total -ge $script:OneTB) {
        $warningLabel.Text = "1 TB WRITTEN WARNING REACHED"
        $warningLabel.ForeColor = $script:Red
    } elseif ($total -ge $script:FiveHundredGB) {
        $warningLabel.Text = "500 GB REACHED / 1 TB ARMED"
        $warningLabel.ForeColor = $script:Orange
    } elseif ($total -ge $script:TwoFiftyGB) {
        $warningLabel.Text = "250 GB REACHED / 500 GB ARMED"
        $warningLabel.ForeColor = $script:Gold
    } else {
        $warningLabel.Text = "250 GB WARNING ARMED"
        $warningLabel.ForeColor = $script:Gold
    }
    Update-SessionTrackers
}

function Poll-Session {
    if (-not $script:SessionRunning) { return }
    $now = Get-Date
    $elapsed = ($now - $script:LastPoll).TotalSeconds
    if ($elapsed -le 0) { return }
    $current = Get-RawDiskCounters
    foreach ($row in $driveGrid.Rows) {
        if ($row.IsNewRow) { continue }
        $index = [int]$row.Tag
        if (-not $script:States.ContainsKey($index)) { continue }
        $state = $script:States[$index]
        if (-not $state.Running) { continue }
        if ($current.ContainsKey($index)) {
            $writeValue = [decimal]$current[$index].Write
            $readValue = [decimal]$current[$index].Read
            $writeDelta = $writeValue - [decimal]$state.StartWrite
            $readDelta = $readValue - [decimal]$state.StartRead
            $pollWrite = $writeValue - [decimal]$state.LastWrite
            if ($writeDelta -lt 0) { $writeDelta = 0 }; if ($readDelta -lt 0) { $readDelta = 0 }; if ($pollWrite -lt 0) { $pollWrite = 0 }
            $state.SessionBytes = [decimal]$state.BaseSessionBytes + $writeDelta
            $state.SessionRead = [decimal]$state.BaseSessionRead + $readDelta
            $state.LiveRate = $pollWrite / [decimal]$elapsed
            $state.LastWrite = $writeValue; $state.LastRead = $readValue
            $row.Cells[6].Value = Format-Bytes $state.SessionBytes
            $row.Cells[7].Value = Format-Bytes $state.SessionRead
            $row.Cells[8].Value = Format-Rate $state.LiveRate
            $row.Cells[9].Value = "Tracking"
        } else {
            $row.Cells[9].Value = "Counter lost"
        }
    }
    $script:LastPoll = $now
    $elapsedValue.Text = ([string]::Format("{0:hh\:mm\:ss\.f}", ($now - $script:SessionStart)))
    Update-Summary
}

function Initialize-DriveState {
    param([int]$Index, [hashtable]$Snapshot, [bool]$PreserveTotals = $false)
    if (-not $Snapshot.ContainsKey($Index)) { return $false }
    $writeValue = [decimal]$Snapshot[$Index].Write
    $readValue = [decimal]$Snapshot[$Index].Read
    [decimal]$baseBytes = 0
    [decimal]$baseRead = 0
    if ($PreserveTotals -and $script:States.ContainsKey($Index)) {
        $baseBytes = [decimal]$script:States[$Index].SessionBytes
        $baseRead = [decimal]$script:States[$Index].SessionRead
    }
    $script:States[$Index] = [pscustomobject]@{
        StartWrite = $writeValue
        LastWrite = $writeValue
        StartRead = $readValue
        LastRead = $readValue
        BaseSessionBytes = $baseBytes
        BaseSessionRead = $baseRead
        SessionBytes = $baseBytes
        SessionRead = $baseRead
        LiveRate = [decimal]0
        Running = $true
    }
    if ($Index -notin $script:SelectedIndexes) { $script:SelectedIndexes = [int[]]@($script:SelectedIndexes + $Index) }
    return $true
}

function Begin-TrackingClock {
    $now = Get-Date
    if (-not $script:SessionStart) {
        $script:SessionStart = $now
        $sessionValue.Text = $now.ToString("yyyy-MM-dd HH:mm:ss")
        $elapsedValue.Text = "00:00:00.0"
    }
    $script:SessionStop = $null
    $script:LastPoll = $now
    $script:SessionRunning = $true
    $pollTimer.Start()
    Update-TrackingControls
}

function Start-DriveSession {
    param([int]$Index)
    if ($script:States.ContainsKey($Index) -and $script:States[$Index].Running) { return }
    $snapshot = Get-RawDiskCounters
    $preserve = $script:States.ContainsKey($Index)
    if (-not (Initialize-DriveState -Index $Index -Snapshot $snapshot -PreserveTotals $preserve)) {
        [System.Windows.Forms.MessageBox]::Show("Windows counters are unavailable for physical disk $Index.", "SB TBW Tracker") | Out-Null
        return
    }
    foreach ($row in $driveGrid.Rows) {
        if (-not $row.IsNewRow -and [int]$row.Tag -eq $Index) { $row.Cells[9].Value = "Tracking"; break }
    }
    Begin-TrackingClock
    Update-Summary
    Set-Status "PHYSICAL DISK $Index TRACKING ACTIVE" $script:Gold
}

function Stop-DriveSession {
    param([int]$Index)
    if (-not $script:States.ContainsKey($Index) -or -not $script:States[$Index].Running) { return }
    Poll-Session
    $script:States[$Index].Running = $false
    $script:States[$Index].LiveRate = [decimal]0
    foreach ($row in $driveGrid.Rows) {
        if (-not $row.IsNewRow -and [int]$row.Tag -eq $Index) {
            $row.Cells[8].Value = "0 B/s"
            $row.Cells[9].Value = "Complete"
            break
        }
    }
    if (-not (Test-AnyDriveRunning)) {
        $pollTimer.Stop()
        $script:SessionRunning = $false
        $script:SessionStop = Get-Date
        Set-Status "SESSION COMPLETE - Review results or save log"
    } else {
        Set-Status "PHYSICAL DISK $Index STOPPED - Other drive tracking remains active"
    }
    Update-Summary
}

function Start-Session {
    if (Test-AnyDriveRunning) { return }
    [int[]]$selected = @()
    foreach ($row in $driveGrid.Rows) {
        if (-not $row.IsNewRow -and [bool]$row.Cells[0].Value) { $selected += [int]$row.Tag }
    }
    if ($selected.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("Select at least one physical drive.", "SB TBW Tracker") | Out-Null
        return
    }
    $snapshot = Get-RawDiskCounters
    $script:States = @{}
    $script:SelectedIndexes = @()
    [int[]]$usable = @()
    foreach ($index in $selected) {
        if (Initialize-DriveState -Index $index -Snapshot $snapshot) { $usable += $index }
    }
    if ($usable.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("Windows physical-disk counters were unavailable for the selected drives.", "SB TBW Tracker") | Out-Null
        return
    }
    $script:SessionStart = $null
    $totalValue.Text = "0 B"; $readTotalValue.Text = "0 B"; $tbProgress.Value = 0; $tbValue.Text = "0.00% of 1 TB"
    $warningLabel.Text = "250 GB WARNING ARMED"; $warningLabel.ForeColor = $script:Gold
    foreach ($row in $driveGrid.Rows) {
        if ($row.IsNewRow) { continue }
        $index = [int]$row.Tag
        $row.Cells[6].Value = "0 B"; $row.Cells[7].Value = "0 B"; $row.Cells[8].Value = "0 B/s"
        $row.Cells[9].Value = if ($script:States.ContainsKey($index)) { "Tracking" } else { "Not selected" }
    }
    Begin-TrackingClock
    Update-Summary
    Set-Status "TRACKING ACTIVE" $script:Gold
}

function Stop-Session {
    if (-not (Test-AnyDriveRunning)) { return }
    Poll-Session
    foreach ($index in @($script:States.Keys)) {
        if ($script:States[$index].Running) {
            $script:States[$index].Running = $false
            $script:States[$index].LiveRate = [decimal]0
        }
    }
    $pollTimer.Stop()
    $script:SessionRunning = $false
    $script:SessionStop = Get-Date
    foreach ($row in $driveGrid.Rows) {
        if ($row.IsNewRow) { continue }
        $index = [int]$row.Tag
        if ($script:States.ContainsKey($index)) { $row.Cells[8].Value = "0 B/s"; $row.Cells[9].Value = "Complete" }
    }
    Update-Summary
    Set-Status "ALL DRIVE TRACKING STOPPED - Review results or save log"
}

function Reset-Session {
    if ($script:SessionRunning) { return }
    $script:States = @{}
    $script:SelectedIndexes = @()
    $script:SessionStart = $null
    $script:SessionStop = $null
    $sessionValue.Text = "Not started"
    $elapsedValue.Text = "00:00:00.0"
    $totalValue.Text = "0 B"
    $readTotalValue.Text = "0 B"
    $tbProgress.Value = 0
    $tbValue.Text = "0.00% of 1 TB"
    $warningLabel.Text = "250 GB WARNING ARMED"
    $warningLabel.ForeColor = $script:Gold
    Rebuild-SessionTrackers
    foreach ($row in $driveGrid.Rows) {
        if ($row.IsNewRow) { continue }
        $row.Cells[6].Value = "0 B"
        $row.Cells[7].Value = "0 B"
        $row.Cells[8].Value = "0 B/s"
        $row.Cells[9].Value = "Ready"
    }
    $saveButton.Enabled = $false
    Set-Status "Ready"
}

function Save-SessionLog {
    if (-not $script:SessionStart -or $script:SessionRunning) { return }
    $dialog = New-Object System.Windows.Forms.SaveFileDialog
    $dialog.Title = "Save benchmark TBW log"
    $dialog.Filter = "CSV file (*.csv)|*.csv|Text report (*.txt)|*.txt"
    $dialog.FileName = "SB_TBW_Log_$($script:SessionStart.ToString('yyyyMMdd_HHmmss')).csv"
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $duration = if ($script:SessionStop) { $script:SessionStop - $script:SessionStart } else { (Get-Date) - $script:SessionStart }
    if ([System.IO.Path]::GetExtension($dialog.FileName).ToLowerInvariant() -eq ".txt") {
        [string[]]$lines = @()
        $lines += "SB TBW Tracker - Session Report"
        $lines += "Version: $($script:Version)"
        $lines += "Started: $($script:SessionStart.ToString('yyyy-MM-dd HH:mm:ss.fff'))"
        $lines += "Stopped: $($script:SessionStop.ToString('yyyy-MM-dd HH:mm:ss.fff'))"
        $lines += "Duration: $([string]::Format('{0:hh\:mm\:ss\.fff}', $duration))"
        $lines += ""
        foreach ($row in $driveGrid.Rows) {
            if ($row.IsNewRow) { continue }
            $index = [int]$row.Tag
            if (-not $script:States.ContainsKey($index)) { continue }
            $bytes = [decimal]$script:States[$index].SessionBytes
            $readBytes = [decimal]$script:States[$index].SessionRead
            $lines += "Physical disk $index | $($row.Cells[2].Value) | $($row.Cells[3].Value) | Drive life written: $($row.Cells[5].Value) | Session written: $bytes bytes ($(Format-Bytes $bytes)) | Session read: $readBytes bytes ($(Format-Bytes $readBytes))"
        }
        $lines += ""
        $lines += "Measurement source: Windows physical-disk cumulative read/write-byte counters."
        $lines += "Writes determine TBW. Reads are informational and do not count toward SSD rated TBW."
        [System.IO.File]::WriteAllLines($dialog.FileName, $lines, [System.Text.UTF8Encoding]::new($false))
    } else {
        [object[]]$records = @()
        foreach ($row in $driveGrid.Rows) {
            if ($row.IsNewRow) { continue }
            $index = [int]$row.Tag
            if (-not $script:States.ContainsKey($index)) { continue }
            $bytes = [decimal]$script:States[$index].SessionBytes
            $readBytes = [decimal]$script:States[$index].SessionRead
            $records += [pscustomobject]@{
                SessionStart = $script:SessionStart.ToString("o")
                SessionStop = $script:SessionStop.ToString("o")
                DurationSeconds = [Math]::Round($duration.TotalSeconds, 3)
                PhysicalDisk = $index
                Model = [string]$row.Cells[2].Value
                Volumes = [string]$row.Cells[3].Value
                DriveLifeWritten = [string]$row.Cells[5].Value
                BytesWritten = $bytes
                GBWritten = [Math]::Round(($bytes / 1000000000), 6)
                TBWritten = [Math]::Round(($bytes / 1000000000000), 9)
                BytesRead = $readBytes
                GBRead = [Math]::Round(($readBytes / 1000000000), 6)
            }
        }
        $records | Export-Csv -Path $dialog.FileName -NoTypeInformation -Encoding UTF8
    }
    Set-Status "Log saved: $([System.IO.Path]::GetFileName($dialog.FileName))"
}

function Get-DesktopScreenshotPath {
    param([string]$CaptureType)
    $desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)
    $timestamp = (Get-Date).ToString("yyyyMMdd_HHmmss")
    return (Join-Path $desktop "SB_TBW_Tracker_${CaptureType}_${timestamp}.png")
}

function Save-AppScreenshot {
    $path = Get-DesktopScreenshotPath "App"
    $form.Activate()
    $form.Refresh()
    [System.Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 120
    $bounds = $form.Bounds
    $bitmap = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
    Set-Status "App screenshot saved to Desktop: $([System.IO.Path]::GetFileName($path))"
}

function Save-DesktopScreenshot {
    $path = Get-DesktopScreenshotPath "Desktop"
    $bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bitmap = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($bounds.Left, $bounds.Top, 0, 0, $bounds.Size)
        $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
    Set-Status "Desktop screenshot saved to Desktop: $([System.IO.Path]::GetFileName($path))"
}

function Show-Support {
    $text = @"
SB TBW TRACKER
Version $($script:Version)

PURPOSE
Measures physical-disk write traffic produced by other applications during a user-controlled Start/Stop window. Read traffic is included as secondary context.

QUICK USE
1. Select one or more physical drives.
2. Press TRACK, or use TRACK on an individual drive card.
3. Run CrystalDiskMark, Samsung Magician, PCMark, SB Pulse Drive, or another workload.
4. Return here and press STOP ALL, or STOP on the applicable drive card.
5. Save a CSV or text log if desired.

COMBINED SESSION TOTAL
The final card reports the combined written, read-information, and live-rate totals for all drives participating in the current session.

MEASUREMENT
The app snapshots Windows cumulative physical-disk read/write-byte counters. Results include all traffic reaching each selected disk during the tracking window, including unrelated background activity. Writes determine the TBW result. Reads do not consume normal NAND program/erase cycles and do not count against rated TBW.

DRIVE LIFE TBW
For supported NVMe drives, DRIVE LIFE TBW reads the drive's cumulative SMART Data Units Written value. One NVMe data unit represents 512,000 bytes. This lifetime value is separate from SESSION WRITTEN. Unsupported, inaccessible, SATA, USB-bridged, or non-reporting devices display N/A rather than an estimate.

REFRESH TBW
Press REFRESH TBW after a benchmark to reread each visible drive's lifetime counter. The status line reports the change since the previous refresh or the original app-load baseline.

SAFETY
This app does not create benchmark files or intentionally write workload data. It writes only when you explicitly save a log. Storage totals use decimal units: 1 TB = 1,000 GB.

COMPATIBILITY
Windows 10/11 64-bit. Unsupported or unavailable counters display N/A rather than creating estimated results.

MULTI-DRIVE TRACKING
Every detected physical drive receives its own scrollable session card and independent TRACK/STOP controls. There is no fixed software limit on the number of drives displayed. The final card always reports the combined session totals for all drives participating in the current session.

Copyright (c) 2026 Jon Bauer. ShrimpBrime(TM). All rights reserved.
"@
    [System.Windows.Forms.MessageBox]::Show($text, "SB TBW Tracker - Support", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
}

function Show-About {
    $about = New-Object Windows.Forms.Form
    $about.Text = "About"
    $about.StartPosition = "CenterParent"
    $about.ClientSize = [Drawing.Size]::new(620,330)
    $about.FormBorderStyle = "FixedDialog"
    $about.MaximizeBox = $false; $about.MinimizeBox = $false
    $about.BackColor=$script:Bg; $about.ForeColor=$script:Text; $about.Font=[Drawing.Font]::new($script:FontFamily,9)
    $picture=New-Object Windows.Forms.PictureBox
    $picture.SetBounds(20,28,235,220); $picture.SizeMode="Zoom"
    $imagePath=Join-Path $PSScriptRoot "assets\chiller_cube.png"
    if(Test-Path $imagePath){$picture.Image=[Drawing.Image]::FromFile($imagePath)}
    $about.Controls.Add($picture)
    $pictureCaption=New-Object Windows.Forms.Label; $pictureCaption.Text="SB Chiller Cube Prototype"; $pictureCaption.SetBounds(20,252,235,22); $pictureCaption.TextAlign="MiddleCenter"; $pictureCaption.ForeColor=$script:Muted; $about.Controls.Add($pictureCaption)
    $heading=New-Object Windows.Forms.Label; $heading.Text="SB TBW TRACKER"; $heading.SetBounds(285,35,310,32); $heading.Font=[Drawing.Font]::new($script:FontFamily,16,[Drawing.FontStyle]::Bold); $heading.ForeColor=$script:Accent; $about.Controls.Add($heading)
    $body=New-Object Windows.Forms.Label; $body.SetBounds(285,78,300,190); $body.Text="Version $($script:Version)`r`n`r`nA lightweight, read-only observer for measuring physical-drive write traffic during third-party benchmark runs.`r`n`r`nSupported NVMe drives can also display cumulative SMART drive-life writes separately from the current session.`r`n`r`nDesigned for Live GBW/TBW tracking."; $body.ForeColor=$script:Text; $about.Controls.Add($body)
    $close=New-FlatButton "CLOSE" 485 276 110 32; $close.Add_Click({$about.Close()}); $about.Controls.Add($close)
    [void]$about.ShowDialog($form)
    if($picture.Image){$picture.Image.Dispose()}
}

function Show-FontPicker {
    $dialog=New-Object Windows.Forms.FontDialog
    $dialog.Font=[Drawing.Font]::new($script:FontFamily,9)
    $dialog.ShowEffects=$false; $dialog.MinSize=8; $dialog.MaxSize=10
    if($dialog.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK){ $script:FontFamily=$dialog.Font.FontFamily.Name; Apply-VisualTheme }
}

function Show-ColorPicker {
    $picker=New-Object Windows.Forms.Form
    $script:ColorPickerForm=$picker
    $picker.Text="Colors and Visuals"; $picker.StartPosition="CenterParent"; $picker.ClientSize=[Drawing.Size]::new(465,275); $picker.FormBorderStyle="FixedDialog"; $picker.MaximizeBox=$false; $picker.MinimizeBox=$false
    $picker.BackColor=$script:Bg; $picker.ForeColor=$script:Text; $picker.Font=[Drawing.Font]::new($script:FontFamily,9)
    $label=New-Object Windows.Forms.Label; $label.Text="ACCENT COLOR"; $label.SetBounds(20,18,180,22); $label.Font=[Drawing.Font]::new($script:FontFamily,10,[Drawing.FontStyle]::Bold); $picker.Controls.Add($label)
    $script:accentSlider=New-Object Windows.Forms.TrackBar; $script:accentSlider.SetBounds(18,48,425,45); $script:accentSlider.Minimum=0; $script:accentSlider.Maximum=359; $script:accentSlider.TickFrequency=30; $script:accentSlider.Value=if($script:SavedHue -ne $null){$script:SavedHue}else{170}; $script:accentSlider.BackColor=$script:Bg; $picker.Controls.Add($script:accentSlider)
    $script:accentSlider.Add_ValueChanged({
        Invoke-SafeUiAction {
            $script:SavedHue=[int]$script:accentSlider.Value
            Set-ThemePalette -Mode $script:VisualTheme -Hue $script:SavedHue
            Apply-VisualTheme
            $colorWindow=$script:ColorPickerForm
            if($colorWindow){
                $colorWindow.BackColor=[System.Drawing.Color]$script:Bg
                $colorWindow.ForeColor=[System.Drawing.Color]$script:Text
            }
        } "changing the accent color"
    })
    $x=18
    foreach($mode in @("Default","Black","Charcoal","Light")){
        $b=New-FlatButton ($mode.ToUpperInvariant()) $x 105 98 31
        $b.Tag=$mode
        $b.Add_Click({
            $script:PendingThemeMode=[string]$this.Tag
            Invoke-SafeUiAction {
                Set-ThemePalette -Mode $script:PendingThemeMode -Hue (Get-CurrentAccentHue)
                Apply-VisualTheme
                $colorWindow=$script:ColorPickerForm
                if($colorWindow){
                    $colorWindow.BackColor=[System.Drawing.Color]$script:Bg
                    $colorWindow.ForeColor=[System.Drawing.Color]$script:Text
                }
            } "changing the visual theme"
        })
        $picker.Controls.Add($b); $x+=106
    }
    $save=New-FlatButton "SAVE VISUALS" 18 170 130 32; $save.Add_Click({Save-VisualSettings; Set-Status "Visual settings saved"}); $picker.Controls.Add($save)
    $clear=New-FlatButton "CLEAR SAVED" 158 170 130 32; $clear.Add_Click({if(Test-Path $script:SettingsFile){Remove-Item -LiteralPath $script:SettingsFile -Force}; Set-Status "Saved visuals cleared"}); $picker.Controls.Add($clear)
    $close=New-FlatButton "CLOSE" 333 219 110 32; $close.Add_Click({$picker.Close()}); $picker.Controls.Add($close)
    [void]$picker.ShowDialog($form)
    $script:ColorPickerForm=$null
}

Load-VisualSettings

$form = New-Object System.Windows.Forms.Form
$form.Text = "SB TBW Tracker"
$form.StartPosition = "CenterScreen"
$form.ClientSize = New-Object System.Drawing.Size(1180, 745)
$form.MinimumSize = New-Object System.Drawing.Size(1000, 785)
$form.BackColor = $script:Bg
$form.ForeColor = $script:Text
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$iconPath=Join-Path $PSScriptRoot "assets\SB_TBW_Tracker.ico"
if(Test-Path $iconPath){$form.Icon=New-Object Drawing.Icon($iconPath)}

$title = New-Object System.Windows.Forms.Label
$title.Text = "SB TBW TRACKER"
$title.Location = New-Object System.Drawing.Point(28, 24)
$title.AutoSize = $true
$title.Font = New-Object System.Drawing.Font("Segoe UI", 19, [System.Drawing.FontStyle]::Bold)
$title.ForeColor = $script:Accent
$form.Controls.Add($title)

$subtitle = New-Object System.Windows.Forms.Label
$subtitle.Text = "External benchmark TBW monitoring - $($script:Version)"
$subtitle.Location = New-Object System.Drawing.Point(31, 62)
$subtitle.AutoSize = $true
$subtitle.ForeColor = $script:Muted
$form.Controls.Add($subtitle)

$colorsButton = New-FlatButton "COLORS" 775 26 82 32
$colorsButton.Anchor = "Top,Right"
$colorsButton.Add_Click({ Invoke-SafeUiAction { Show-ColorPicker } "opening Colors" })
$form.Controls.Add($colorsButton)

$fontButton = New-FlatButton "FONT" 867 26 72 32
$fontButton.Anchor = "Top,Right"
$fontButton.Add_Click({ Invoke-SafeUiAction { Show-FontPicker } "opening Font selection" })
$form.Controls.Add($fontButton)

$aboutButton = New-FlatButton "ABOUT" 949 26 82 32
$aboutButton.Anchor = "Top,Right"
$aboutButton.Add_Click({ Invoke-SafeUiAction { Show-About } "opening About" })
$form.Controls.Add($aboutButton)

$supportButton = New-FlatButton "SUPPORT" 1041 26 109 32
$supportButton.Anchor = "Top,Right"
$supportButton.Add_Click({ Invoke-SafeUiAction { Show-Support } "opening Support" })
$form.Controls.Add($supportButton)

$driveToggleButton = New-FlatButton "HIDE DRIVES  ^" 1018 66 132 28
$driveToggleButton.Anchor = "Top,Right"
$form.Controls.Add($driveToggleButton)

$driveGrid = New-Object System.Windows.Forms.DataGridView
$driveGrid.Location = New-Object System.Drawing.Point(28, 102)
$driveGrid.Size = New-Object System.Drawing.Size(1122, 285)
$driveGrid.Anchor = "Top,Left,Right"
$driveGrid.BackgroundColor = $script:Panel2
$driveGrid.BorderStyle = "None"
$driveGrid.GridColor = [System.Drawing.Color]::FromArgb(45, 68, 84)
$driveGrid.EnableHeadersVisualStyles = $false
$driveGrid.ColumnHeadersDefaultCellStyle.BackColor = $script:Panel
$driveGrid.ColumnHeadersDefaultCellStyle.ForeColor = $script:Text
$driveGrid.ColumnHeadersDefaultCellStyle.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$driveGrid.ColumnHeadersHeight = 34
$driveGrid.RowHeadersVisible = $false
$driveGrid.AllowUserToAddRows = $false
$driveGrid.AllowUserToDeleteRows = $false
$driveGrid.AllowUserToResizeRows = $false
$driveGrid.SelectionMode = "FullRowSelect"
$driveGrid.MultiSelect = $false
$driveGrid.AutoSizeRowsMode = "None"
$driveGrid.RowTemplate.Height = 34
$driveGrid.DefaultCellStyle.BackColor = $script:Panel2
$driveGrid.DefaultCellStyle.ForeColor = $script:Text
$driveGrid.DefaultCellStyle.SelectionBackColor = [System.Drawing.Color]::FromArgb(30, 80, 92)
$driveGrid.DefaultCellStyle.SelectionForeColor = $script:Text

$trackColumn = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$trackColumn.HeaderText = "TRACK"
$trackColumn.Width = 58
$driveGrid.Columns.Add($trackColumn) | Out-Null
foreach ($spec in @(
    @{ Name="DISK"; Width=115 },
    @{ Name="MODEL"; Width=245 },
    @{ Name="VOLUMES"; Width=100 },
    @{ Name="SIZE"; Width=85 },
    @{ Name="DRIVE LIFE TBW"; Width=120 },
    @{ Name="SESSION WRITTEN"; Width=125 },
    @{ Name="READ (INFO)"; Width=105 },
    @{ Name="WRITE RATE"; Width=100 },
    @{ Name="STATUS"; Width=95 }
)) {
    $column = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $column.HeaderText = $spec.Name
    $column.Width = $spec.Width
    $column.ReadOnly = $true
    $driveGrid.Columns.Add($column) | Out-Null
}
$driveGrid.Columns[2].AutoSizeMode = "Fill"
$form.Controls.Add($driveGrid)

$summaryPanel = New-Object System.Windows.Forms.Panel
$summaryPanel.Location = New-Object System.Drawing.Point(28, 407)
$summaryPanel.Size = New-Object System.Drawing.Size(1122, 128)
$summaryPanel.Anchor = "Top,Left,Right"
$summaryPanel.BackColor = $script:Panel
$summaryPanel.Visible = $false
$form.Controls.Add($summaryPanel)

function Add-SummaryPair {
    param([string]$Name, [System.Windows.Forms.Label]$ValueLabel, [int]$X)
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Name
    $label.Location = New-Object System.Drawing.Point($X, 18)
    $label.AutoSize = $true
    $label.ForeColor = $script:Muted
    $summaryPanel.Controls.Add($label)
    $ValueLabel.Location = New-Object System.Drawing.Point($X, 43)
    $ValueLabel.AutoSize = $true
    $ValueLabel.Font = New-Object System.Drawing.Font("Segoe UI", 17, [System.Drawing.FontStyle]::Bold)
    $ValueLabel.ForeColor = $script:Gold
    $summaryPanel.Controls.Add($ValueLabel)
}

$sessionValue = New-Object System.Windows.Forms.Label
$sessionValue.Text = "Not started"
Add-SummaryPair "SESSION START" $sessionValue 22

$elapsedValue = New-Object System.Windows.Forms.Label
$elapsedValue.Text = "00:00:00.0"
Add-SummaryPair "ELAPSED" $elapsedValue 310

$totalValue = New-Object System.Windows.Forms.Label
$totalValue.Text = "0 B"
Add-SummaryPair "TOTAL WRITTEN" $totalValue 520

$readTotalValue = New-Object System.Windows.Forms.Label
$readTotalValue.Text = "0 B"
Add-SummaryPair "TOTAL READ (INFO)" $readTotalValue 690

$warningLabel = New-Object System.Windows.Forms.Label
$warningLabel.Text = "250 GB WARNING ARMED"
$warningLabel.Location = New-Object System.Drawing.Point(875, 18)
$warningLabel.AutoSize = $true
$warningLabel.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$warningLabel.ForeColor = $script:Gold
$summaryPanel.Controls.Add($warningLabel)

$tbProgress = New-Object System.Windows.Forms.ProgressBar
$tbProgress.Location = New-Object System.Drawing.Point(875, 46)
$tbProgress.Size = New-Object System.Drawing.Size(220, 21)
$tbProgress.Minimum = 0
$tbProgress.Maximum = 100
$summaryPanel.Controls.Add($tbProgress)

$tbValue = New-Object System.Windows.Forms.Label
$tbValue.Text = "0.00% of 1 TB"
$tbValue.Location = New-Object System.Drawing.Point(875, 76)
$tbValue.AutoSize = $true
$tbValue.ForeColor = $script:Muted
$summaryPanel.Controls.Add($tbValue)

$sessionTrackerTitle = New-Object System.Windows.Forms.Label
$sessionTrackerTitle.Text = "INDIVIDUAL DRIVE SESSION TRACKERS"
$sessionTrackerTitle.Location = New-Object System.Drawing.Point(28, 407)
$sessionTrackerTitle.AutoSize = $true
$sessionTrackerTitle.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$sessionTrackerTitle.ForeColor = $script:Muted
$sessionTrackerTitle.Anchor = "Bottom,Left"
$form.Controls.Add($sessionTrackerTitle)

$sessionTrackerPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$sessionTrackerPanel.Location = New-Object System.Drawing.Point(28, 433)
$sessionTrackerPanel.Size = New-Object System.Drawing.Size(1122, 145)
$sessionTrackerPanel.Anchor = "Bottom,Left,Right"
$sessionTrackerPanel.BackColor = $script:Bg
$sessionTrackerPanel.AutoScroll = $true
$sessionTrackerPanel.WrapContents = $false
$sessionTrackerPanel.FlowDirection = "LeftToRight"
$sessionTrackerPanel.Padding = New-Object System.Windows.Forms.Padding(0)
$sessionTrackerPanel.Add_MouseWheel({
    param($sender, $eventArgs)
    $currentX = -$sender.AutoScrollPosition.X
    $direction = if ($eventArgs.Delta -gt 0) { -1 } else { 1 }
    $nextX = [Math]::Max(0, $currentX + ($direction * 120))
    $sender.AutoScrollPosition = New-Object System.Drawing.Point($nextX, 0)
    [SBNvmeSmart]::HideHorizontalScrollBar($sender.Handle)
})
$sessionTrackerPanel.Add_Layout({
    if ($sessionTrackerPanel.IsHandleCreated) {
        [SBNvmeSmart]::HideHorizontalScrollBar($sessionTrackerPanel.Handle)
    }
})
$form.Controls.Add($sessionTrackerPanel)

$startButton = New-FlatButton "TRACK" 28 596 145 38
$startButton.BackColor = [System.Drawing.Color]::FromArgb(16, 82, 74)
$startButton.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$startButton.Anchor = "Bottom,Left"
$startButton.Add_Click({ Invoke-SafeUiAction { Start-Session } "starting tracking" })
$form.Controls.Add($startButton)

$stopButton = New-FlatButton "STOP ALL" 183 596 115 38
$stopButton.BackColor = [System.Drawing.Color]::FromArgb(105, 28, 28)
$stopButton.FlatAppearance.BorderColor = $script:Red
$stopButton.Enabled = $false
$stopButton.Anchor = "Bottom,Left"
$stopButton.Add_Click({ Invoke-SafeUiAction { Stop-Session } "stopping tracking" })
$form.Controls.Add($stopButton)

$resetButton = New-FlatButton "RESET" 308 596 105 38
$resetButton.Anchor = "Bottom,Left"
$resetButton.Add_Click({ Invoke-SafeUiAction { Reset-Session } "resetting the session" })
$form.Controls.Add($resetButton)

$saveButton = New-FlatButton "SAVE LOG" 423 596 120 38
$saveButton.Enabled = $false
$saveButton.Anchor = "Bottom,Left"
$saveButton.Add_Click({ Invoke-SafeUiAction { Save-SessionLog } "saving the session log" })
$form.Controls.Add($saveButton)

$refreshButton = New-FlatButton "REFRESH DRIVES" 553 596 140 38
$refreshButton.Anchor = "Bottom,Left"
$refreshButton.Add_Click({ Invoke-SafeUiAction { Refresh-DriveGrid } "refreshing drives" })
$form.Controls.Add($refreshButton)

$appScreenshotButton = New-FlatButton "APP SCREENSHOT" 703 596 150 38
$appScreenshotButton.Anchor = "Bottom,Left"
$appScreenshotButton.Add_Click({ Invoke-SafeUiAction { Save-AppScreenshot } "capturing the application screenshot" })
$form.Controls.Add($appScreenshotButton)

$desktopScreenshotButton = New-FlatButton "DESKTOP SCREENSHOT" 863 596 175 38
$desktopScreenshotButton.Anchor = "Bottom,Left"
$desktopScreenshotButton.Add_Click({ Invoke-SafeUiAction { Save-DesktopScreenshot } "capturing the desktop screenshot" })
$form.Controls.Add($desktopScreenshotButton)

$tbwRefreshButton = New-FlatButton "REFRESH TBW" 1048 596 102 38
$tbwRefreshButton.Anchor = "Bottom,Left"
$tbwRefreshButton.Add_Click({ Invoke-SafeUiAction { Refresh-LifetimeTBW } "refreshing drive-life TBW" })
$form.Controls.Add($tbwRefreshButton)

$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Text = "Initializing..."
$statusLabel.Location = New-Object System.Drawing.Point(28, 680)
$statusLabel.AutoSize = $true
$statusLabel.Anchor = "Bottom,Left"
$statusLabel.ForeColor = $script:Accent
$form.Controls.Add($statusLabel)

$readOnlyLabel = New-Object System.Windows.Forms.Label
$readOnlyLabel.Text = "READ-ONLY"
$readOnlyLabel.AutoSize = $true
$readOnlyLabel.Anchor = "Bottom,Right"
$readOnlyLabel.ForeColor = $script:Muted
$readOnlyLabel.Location = New-Object System.Drawing.Point(795, 680)
$form.Controls.Add($readOnlyLabel)

$driveToggleButton.Add_Click({
    Invoke-SafeUiAction {
        if (-not $script:DriveGridCollapsed) {
            $script:DriveGridCollapsed = $true
            $driveGrid.Visible = $false
            $driveToggleButton.Text = "SHOW DRIVES  v"
            $form.MinimumSize = New-Object System.Drawing.Size(1000, 480)
            $newHeight = [Math]::Max(440, $form.ClientSize.Height - $script:DriveGridCollapseDelta)
            $form.ClientSize = New-Object System.Drawing.Size($form.ClientSize.Width, $newHeight)
        } else {
            $script:DriveGridCollapsed = $false
            $newHeight = $form.ClientSize.Height + $script:DriveGridCollapseDelta
            $form.ClientSize = New-Object System.Drawing.Size($form.ClientSize.Width, $newHeight)
            $form.MinimumSize = New-Object System.Drawing.Size(1000, 785)
            $driveGrid.Visible = $true
            $driveToggleButton.Text = "HIDE DRIVES  ^"
        }
        Update-SessionCardLayout
    } "toggling the drive-selection table"
})

$form.Add_Resize({ Update-SessionCardLayout })

$pollTimer = New-Object System.Windows.Forms.Timer
$pollTimer.Interval = 250
$pollTimer.Add_Tick({ Invoke-SafeUiAction { Poll-Session } "polling disk counters" })

$form.Add_FormClosing({
    if ($script:SessionRunning) {
        $choice = [System.Windows.Forms.MessageBox]::Show(
            "Tracking is active. Stop the session and close?",
            "SB TBW Tracker",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question
        )
        if ($choice -ne [System.Windows.Forms.DialogResult]::Yes) {
            $_.Cancel = $true
            return
        }
        Stop-Session
    }
})

$form.Add_Shown({ Invoke-SafeUiAction { Apply-VisualTheme; Refresh-DriveGrid } "initializing the application" })
[void]$form.ShowDialog()
