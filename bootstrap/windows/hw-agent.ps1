# Agente de hardware del homelab: lee HWiNFO (registro de "Gadget"), el espacio de los discos y los eventos de
# error de Windows, y los envia por OTLP/HTTP al cluster. Sin admin. Lo instala install-hw-agent.ps1.
# Este fichero debe seguir siendo ASCII (Windows PowerShell 5.1).
param([string]$Endpoint = 'https://otlp.hub.localtest.me', [int]$IntervalSeconds = 15, [switch]$Once)
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'homelab'
$log = Join-Path $dir 'hw-agent.log'
$state = Join-Path $dir 'hw-agent.last-event'
$inv = [Globalization.CultureInfo]::InvariantCulture

$mutex = New-Object Threading.Mutex($false, 'Local\homelab-hw-agent')
if (-not $Once -and -not $mutex.WaitOne(0)) { exit 0 }

$secure = Get-Content (Join-Path $dir 'otlp.key') | ConvertTo-SecureString   # cifrada con DPAPI (este usuario)
$key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))

function Attr($k, $v) { @{ key = $k; value = @{ stringValue = [string]$v } } }
# k8s.pod.ip ficticia: impide que el colector atribuya estos datos al pod de Envoy que los reenvia
$resource = @{ attributes = @((Attr 'service.name' 'windows-host'), (Attr 'service.instance.id' $env:COMPUTERNAME.ToLower()), (Attr 'k8s.pod.ip' 'none')) }
function NowNano { [string]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000000) }
function Point($value, $attrs) { @{ timeUnixNano = (NowNano); asDouble = [double]$value; attributes = @($attrs) } }
function Send($path, $body) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Depth 12 -Compress))
    Invoke-RestMethod -Uri "$Endpoint$path" -Method Post -ContentType 'application/json' -Headers @{ 'x-api-key' = $key } -Body $bytes -TimeoutSec 10 | Out-Null
}

function Get-HwinfoPoints {
    $points = New-Object Collections.ArrayList
    $reg = $null
    if (Get-Process HWiNFO64 -ErrorAction SilentlyContinue) { $reg = Get-ItemProperty 'HKCU:\SOFTWARE\HWiNFO64\VSB' -ErrorAction SilentlyContinue }
    $seen = @{}
    if ($reg) {
        foreach ($name in $reg.PSObject.Properties.Name) {
            if ($name -notmatch '^Label(\d+)$') { continue }
            $i = $Matches[1]
            $raw = [string]$reg."ValueRaw$i"
            $number = 0.0
            if ($raw -match '^(S.|Yes)$') { $number = 1 }
            elseif ($raw -eq 'No') { $number = 0 }
            elseif (-not [double]::TryParse($raw, [Globalization.NumberStyles]::Float, $inv, [ref]$number)) { continue }
            # el numero de serie de los discos se recorta a sus 4 ultimos caracteres
            $sensor = [string]$reg."Sensor$i" -replace '\([0-9A-Z_]{4,}([0-9A-Z]{4})\)', '($1)'
            $reading = [string]$reg."Label$i"
            $unit = [string]$reg."Value$i" -replace '^\S+\s*', ''
            $id = "$sensor|$reading|$unit"
            if ($seen[$id]) { continue }
            $seen[$id] = $true
            [void]$points.Add((Point $number @((Attr 'sensor' $sensor), (Attr 'reading' $reading), (Attr 'unit' $unit))))
        }
    }
    return , $points
}

function Send-Metrics {
    $hw = Get-HwinfoPoints
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object Size)
    $metrics = @(
        @{ name = 'hwinfo_up'; gauge = @{ dataPoints = @((Point ([int]($hw.Count -gt 0)) @())) } },
        @{ name = 'windows_volume_size_bytes'; gauge = @{ dataPoints = @($disks | ForEach-Object { Point $_.Size @((Attr 'volume' $_.DeviceID)) }) } },
        @{ name = 'windows_volume_free_bytes'; gauge = @{ dataPoints = @($disks | ForEach-Object { Point $_.FreeSpace @((Attr 'volume' $_.DeviceID)) }) } }
    )
    if ($hw.Count) { $metrics += @{ name = 'hwinfo_value'; gauge = @{ dataPoints = @($hw) } } }
    Send '/v1/metrics' @{ resourceMetrics = @(@{ resource = $resource; scopeMetrics = @(@{ scope = @{ name = 'hw-agent' }; metrics = $metrics }) }) }
    return $hw.Count
}

# Errores criticos y de error del log System, y todo lo de WHEA (errores de hardware)
function Send-Events {
    $since = (Get-Date).AddHours(-24)
    if (Test-Path $state) { $since = [datetime]::Parse((Get-Content $state), $inv, [Globalization.DateTimeStyles]::RoundtripKind) }
    $now = Get-Date
    $events = @()
    foreach ($filter in @(@{ LogName = 'System'; Level = 1, 2; StartTime = $since },
                          @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Level = 3; StartTime = $since })) {
        $events += @(Get-WinEvent -FilterHashtable $filter -MaxEvents 200 -ErrorAction SilentlyContinue)
    }
    if ($events.Count) {
        $records = @($events | Sort-Object TimeCreated | ForEach-Object {
            $msg = [string]$_.Message; if ($msg.Length -gt 800) { $msg = $msg.Substring(0, 800) }
            @{ timeUnixNano = [string](([DateTimeOffset]$_.TimeCreated).ToUnixTimeMilliseconds() * 1000000)
               severityText = $(if ($_.Level -le 2) { 'ERROR' } else { 'WARN' })
               body = @{ stringValue = "$($_.ProviderName) [$($_.Id)] $msg" }
               attributes = @((Attr 'provider' $_.ProviderName), (Attr 'event_id' $_.Id)) }
        })
        Send '/v1/logs' @{ resourceLogs = @(@{ resource = $resource; scopeLogs = @(@{ scope = @{ name = 'hw-agent' }; logRecords = $records }) }) }
    }
    Set-Content $state $now.ToString('o')
}

$tick = 0
$failing = $false
while ($true) {
    try {
        $count = Send-Metrics
        if ($tick % 4 -eq 0) { Send-Events }
        if ($Once) { "lecturas enviadas: $count"; break }
        if ($failing) { Add-Content $log "$(Get-Date -Format s) envio recuperado"; $failing = $false }
    } catch {
        if ($Once) { throw }
        # con el cluster apagado fallara siempre: se anota solo el primer fallo de cada racha
        if (-not $failing) {
            if ((Test-Path $log) -and (Get-Item $log).Length -gt 1MB) { Remove-Item $log }
            Add-Content $log "$(Get-Date -Format s) $($_.Exception.Message)"; $failing = $true
        }
    }
    $tick++
    Start-Sleep -Seconds $IntervalSeconds
}
