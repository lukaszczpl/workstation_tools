param (
    [Parameter(Mandatory = $false)]
    [int]$TargetValue = 0
)

$signature = @'
[DllImport("user32.dll")]
public static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);
public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

[DllImport("dxva2.dll", SetLastError = true)]
public static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint pdwNumberOfPhysicalMonitors);

[DllImport("dxva2.dll", SetLastError = true)]
public static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint dwPhysicalMonitorArraySize, [Out] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

[DllImport("dxva2.dll", SetLastError = true)]
public static extern bool SetVCPFeature(IntPtr hMonitor, byte bVCPCode, uint dwNewValue);

[DllImport("dxva2.dll", SetLastError = true)]
public static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr hMonitor, byte bVCPCode, out uint pvct, out uint pdwCurrentValue, out uint pdwMaximumValue);

[DllImport("dxva2.dll", SetLastError = true)]
public static extern bool DestroyPhysicalMonitors(uint dwPhysicalMonitorArraySize, [Out] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

[StructLayout(LayoutKind.Sequential)]
public struct RECT { public int left; public int top; public int right; public int bottom; }

[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
public struct PHYSICAL_MONITOR {
    public IntPtr hPhysicalMonitor;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
    public string szPhysicalMonitorDescription;
}
'@

$type = Add-Type -MemberDefinition $signature -Name "PnpMonitorParamV2" -Namespace "Win32" -PassThru

# ==============================================================================
# NAZWA MONITORA DO FILTROWANIA
# ==============================================================================
$targetMonitorName = "PL2792QC"
# ==============================================================================

# 1. Sprawdzenie obecnosci monitora przez Get-PnpDevice
$pnpMonitor = Get-PnpDevice -Class Monitor -Status OK | Where-Object { $_.FriendlyName -like "*$targetMonitorName*" } | Select-Object -First 1

if (-not $pnpMonitor) {
    Write-Warning "Nie znaleziono w systemie urzadzenia Pnp o nazwie: $targetMonitorName"
    return
}

$hardwareId = ($pnpMonitor.InstanceId -split "\\")[1]
Write-Host "Zlokalizowano sprzet Pnp: $($pnpMonitor.FriendlyName) [$hardwareId]" -ForegroundColor Cyan

# 2. Pobieramy liste monitorow z API Windows
$monitors = New-Object System.Collections.Generic.List[IntPtr]
$enumProc = [Win32.PnpMonitorParamV2+MonitorEnumProc]{
    param($hMonitor, $hdcMonitor, $lprcMonitor, $dwData)
    $monitors.Add($hMonitor) | Out-Null
    return $true
}
[Win32.PnpMonitorParamV2]::EnumDisplayMonitors([IntPtr]::Zero, [IntPtr]::Zero, $enumProc, [IntPtr]::Zero) | Out-Null

$success = $false

# 3. Glowna petla
foreach ($hMonitor in $monitors) {
    $numPhys = 0
    if ([Win32.PnpMonitorParamV2]::GetNumberOfPhysicalMonitorsFromHMONITOR($hMonitor, [ref]$numPhys) -and $numPhys -gt 0) {
        $physicalMonitors = New-Object Win32.PnpMonitorParamV2+PHYSICAL_MONITOR[] $numPhys
        
        if ([Win32.PnpMonitorParamV2]::GetPhysicalMonitorsFromHMONITOR($hMonitor, $numPhys, $physicalMonitors)) {
            foreach ($phys in $physicalMonitors) {
                $desc = $phys.szPhysicalMonitorDescription
                
                if ($desc -like "*iiyama*" -or $desc -like "*PL*" -or $desc -like "*Generic*") {
                    
                    if ($TargetValue -gt 0) {
                        # --- TRYB 1: ZMIANA ZRODLA (Podano parametr) ---
                        Write-Host "Wysylam komende zmiany zrodla na wartosc: $TargetValue" -ForegroundColor Green
                        [Win32.PnpMonitorParamV2]::SetVCPFeature($phys.hPhysicalMonitor, 0x60, $TargetValue)
                        $success = $true
                    } else {
                        # --- TRYB 2: ODCZYT WARTOSCI (Brak parametru) ---
                        $currentVal = 0; $maxVal = 0; $vcpType = 0
                        if ([Win32.PnpMonitorParamV2]::GetVCPFeatureAndVCPFeatureReply($phys.hPhysicalMonitor, 0x60, [ref]$vcpType, [ref]$currentVal, [ref]$maxVal)) {
                            Write-Host "=== ODCZYTANE PARAMETRY MONITORA ===" -ForegroundColor Yellow
                            Write-Host "Aktualnie aktywne zrodlo (wartosc): $currentVal" -ForegroundColor Green
                            Write-Host "Maksymalna obslugiwana wartosc: $maxVal" -ForegroundColor Gray
                            Write-Host "====================================" -ForegroundColor Yellow
                            
                            # Instrukcja wywolania z parametrami dla uzytkownika
                            Write-Host "`n[INFO] Aby zmienic zrodlo obrazu, uruchom ten skrypt z parametrem -TargetValue:" -ForegroundColor White
                            Write-Host "  .\ChgMonitorInput.ps1 -TargetValue 16    (Wymuszenie wejscia USB-C)" -ForegroundColor Gray
                            Write-Host "  .\ChgMonitorInput.ps1 -TargetValue 17    (Wymuszenie wejscia HDMI 1)" -ForegroundColor Gray
                            Write-Host "  .\ChgMonitorInput.ps1 -TargetValue 15    (Wymuszenie wejscia DisplayPort)" -ForegroundColor Gray
                            $success = $true
                        }
                    }
                }
            }
            [Win32.PnpMonitorParamV2]::DestroyPhysicalMonitors($numPhys, $physicalMonitors) | Out-Null
        }
    }
}

if (-not $success) {
    Write-Warning "Operacja DDC/CI nie powiodla sie dla monitora iiyama."
}
