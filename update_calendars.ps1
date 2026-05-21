# Calendar Data Fetcher - WITH RECURRENCE SUPPORT (COUNT FIXED)
# Fetches ICS files, parses basic & recurring events, saves to calendar_data.js

$ErrorActionPreference = "Stop"

function Get-CalendarEvents {
    # 1. Read Config
    $configPath = Join-Path $PSScriptRoot "config.json"
    if (-not (Test-Path $configPath)) { Write-Error "Config file not found!"; return }
    $configContent = Get-Content $configPath -Raw
    $config = $configContent | ConvertFrom-Json
    $calendars = $config.calendars

    # 2. Date Range (Next 30 Days)
    $today = Get-Date -Hour 0 -Minute 0 -Second 0
    $endParams = @{ Year = $today.Year; Month = $today.Month; Day = $today.Day }
    $endDate = (Get-Date @endParams).AddDays(30) 
    Write-Host "Scanning range: $($today.ToShortDateString()) to $($endDate.ToShortDateString())" -ForegroundColor Cyan

    # Timezone Mapping
    $ianaToWindows = @{
        "America/Los_Angeles" = "Pacific Standard Time"
        "America/New_York"    = "Eastern Standard Time"
        "Etc/UTC"             = "UTC"
    }

    $allEvents = @()

    foreach ($cal in $calendars) {
        Write-Host "Fetching: $($cal.name) ..." -ForegroundColor Yellow
        try {
            if ([Net.ServicePointManager]::SecurityProtocol -notmatch 'Tls12') {
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            }
            $icsContent = (Invoke-WebRequest -Uri $cal.url -UseBasicParsing).Content
            $icsLines = $icsContent -split "[\r\n]+"
            
            # --- Parse ICS Line by Line ---
            $events = @()
            $inEvent = $false
            $currentEvent = @{}

            foreach ($line in $icsLines) {
                if ($line -eq "BEGIN:VEVENT") {
                    $inEvent = $true
                    $currentEvent = @{ "raw" = ""; "rrule" = $null; "uid" = "" }
                    continue
                }
                if ($line -eq "END:VEVENT") {
                    $inEvent = $false
                    $block = $currentEvent.raw
                    
                    if ($block -match 'UID:(.*)') { $currentEvent.uid = $matches[1].Trim() }
                    if ($block -match 'RRULE:(.*)') { $currentEvent.rrule = $matches[1].Trim() }
                    
                    if ($block -match 'DTSTART(?:;TZID=([^:;]+))?.*:([0-9TZr]+)') {
                        $tzId = $matches[1]
                        $rawDt = $matches[2].Trim()
                        $isAllDay = ($matches[0] -match 'VALUE=DATE')
                        
                        $dtStart = $null
                        try {
                            if ($rawDt.Length -eq 8) {
                                $dtStart = [DateTime]::ParseExact($rawDt, "yyyyMMdd", $null)
                                $isAllDay = $true
                            } elseif ($rawDt.Length -ge 15) {
                                $cleanDt = $rawDt.Substring(0, 15)
                                $tempDt = [DateTime]::ParseExact($cleanDt, "yyyyMMddTHHmmss", $null)
                                if ($rawDt -like "*Z") {
                                    $dtStart = [DateTime]::SpecifyKind($tempDt, [System.DateTimeKind]::Utc).ToLocalTime()
                                } elseif (-not [string]::IsNullOrWhiteSpace($tzId)) {
                                    $tzKey = $tzId.Trim('"')
                                    $winId = if ($ianaToWindows.ContainsKey($tzKey)) { $ianaToWindows[$tzKey] } else { $tzKey }
                                    try {
                                        $tzInfo = [TimeZoneInfo]::FindSystemTimeZoneById($winId)
                                        $dtStart = [TimeZoneInfo]::ConvertTime($tempDt, $tzInfo, [TimeZoneInfo]::Local)
                                    } catch { $dtStart = $tempDt }
                                } else { $dtStart = $tempDt }
                            }
                        } catch {}
                        
                        if ($dtStart) {
                            $currentEvent.start = $dtStart
                            $currentEvent.isAllDay = $isAllDay
                            $currentEvent.summary = if ($block -match 'SUMMARY:(.*)') { $matches[1].Trim() } else { "No Title" }
                            $events += $currentEvent
                        }
                    }
                }
                if ($inEvent) { $currentEvent.raw += "$line`n" }
            }

            # --- Expand Events ---
            foreach ($ev in $events) {
                $start = $ev.start
                $instances = @()

                # Fix for 00:00 -> All Day
                if ($start.Hour -eq 0 -and $start.Minute -eq 0 -and $start.Second -eq 0) {
                    $ev.isAllDay = $true
                }

                if ($ev.rrule) {
                    # --- RECURRENCE ---
                    $parts = $ev.rrule -split ';'
                    $rParams = @{}
                    foreach ($p in $parts) { $k,$v=$p -split '='; $rParams[$k]=$v }
                    
                    $freq = $rParams["FREQ"]
                    $interval = if ($rParams["INTERVAL"]) { [int]$rParams["INTERVAL"] } else { 1 }
                    $until = if ($rParams["UNTIL"]) { 
                         try { [DateTime]::ParseExact($rParams["UNTIL"].Substring(0,15), "yyyyMMddTHHmmss", $null) } catch { [DateTime]::MaxValue }
                    } else { [DateTime]::MaxValue }
                    
                    # Handle COUNT
                    $countLimit = if ($rParams["COUNT"]) { [int]$rParams["COUNT"] } else { [int]::MaxValue }

                    $current = $start
                    $occurrences = 0
                    
                    # Optimization: Jump check (ONLY if no COUNT limit)
                    # If there IS a count, we MUST iterate from start to count the occurrences correctly.
                    # If infinite, we can jump.
                    
                    if ($countLimit -eq [int]::MaxValue) {
                        # Jump Logic
                         if ($freq -eq "YEARLY") {
                            while ($current.Year -lt $today.Year - 1) { $current = $current.AddYears($interval) }
                        } elseif ($freq -eq "MONTHLY") {
                            while ($current -lt $today.AddMonths(-2)) { $current = $current.AddMonths($interval) }
                        } elseif ($freq -eq "WEEKLY") {
                            $diff = ($today - $current).Days
                            if ($diff -gt 14) { 
                                $cycles = [Math]::Floor($diff / (7 * $interval))
                                if ($cycles -gt 0) { $current = $current.AddDays($cycles * 7 * $interval) }
                            }
                        }
                    }

                    # Iterate
                    while ($current -le $endDate -and $current -le $until -and $current.Year -le $endDate.Year + 1) {
                         $occurrences++
                         if ($occurrences -gt $countLimit) { break }
                         
                         if ($current -ge $today) {
                             $instances += $current
                         }
                         
                         # Advance
                         if ($freq -eq "DAILY") { $current = $current.AddDays($interval) }
                         elseif ($freq -eq "WEEKLY") { $current = $current.AddDays(7 * $interval) }
                         elseif ($freq -eq "MONTHLY") { $current = $current.AddMonths($interval) }
                         elseif ($freq -eq "YEARLY") { $current = $current.AddYears($interval) }
                         else { break }
                    }

                } else {
                    if ($start -ge $today -and $start -le $endDate) {
                        $instances += $start
                    }
                }

                foreach ($inst in $instances) {
                    $timeStr = if ($ev.isAllDay) { "All Day" } else { $inst.ToString("HH:mm") }
                    $allEvents += [PSCustomObject]@{
                        Date    = $inst.Date
                        Time    = $timeStr
                        Title   = $ev.summary
                        Color   = $cal.color
                        SortKey = $inst
                    }
                }
            }
        } catch { Write-Warning "Error processing $($cal.name): $_" }
    }

    $grouped = $allEvents | Group-Object Date | Sort-Object { [DateTime]$_.Name } | Select-Object -First 15
    
    $finalData = @()
    if ($grouped) {
        foreach ($g in $grouped) {
            $d = [DateTime]$g.Name
            $dateStr = $d.ToString("yyyy-MM-dd")
            $label = $d.ToString("MMM ddd")
            
            $dayEvs = $g.Group | Sort-Object SortKey
            $jsEvs = @()
            foreach ($e in $dayEvs) {
                $jsEvs += @{ title = $e.Title; time = $e.Time; color = $e.Color }
            }
            $finalData += @{ dateStr = $dateStr; dayNum = $d.ToString("dd"); dayLabel = $label; events = $jsEvs }
        }
    } else {
        $todayStr = $today.ToString("yyyy-MM-dd")
        $finalData += @{ dateStr = $todayStr; dayNum = $today.ToString("dd"); dayLabel = "Today"; events = @() }
    }

    $json = $finalData | ConvertTo-Json -Depth 5 -Compress
    $jsPath = Join-Path $PSScriptRoot "calendar_data.js"
    Set-Content -Path $jsPath -Value "window.CALENDAR_DATA_SOURCE = $json;" -Encoding UTF8
    Write-Host "Saved data to $jsPath" -ForegroundColor Green
    Write-Host "Generated $($finalData.Count) days."
}

Get-CalendarEvents
