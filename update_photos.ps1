# Google Photos Album Updater (v6 - Regex Metadata)
# Usage: Right-click and "Run with PowerShell"

$ErrorActionPreference = "Stop"

function Update-DashboardPhotos {
    Write-Host "=== Google Photos Album Updater (v6 - Regex Metadata) ===" -ForegroundColor Cyan
    
    # 1. Read Config
    $configPath = Join-Path $PSScriptRoot "config.json"
    if (-not (Test-Path $configPath)) {
        Write-Error "Config file not found at $configPath"
        return
    }
    
    $jsonContent = Get-Content $configPath -Raw -Encoding UTF8
    $config = $jsonContent | ConvertFrom-Json

    # 2. Get Album URL
    $configAlbumUrl = $config.photos.albumUrl
    $url = $configAlbumUrl

    if ([string]::IsNullOrWhiteSpace($url)) {
        Write-Warning "No 'albumUrl' found in config.json."
        return
    }

    Write-Host "Fetching album data from: $url" -ForegroundColor Gray

    try {
        # 3. Fetch HTML content
        $response = Invoke-WebRequest -Uri $url -UseBasicParsing -UserAgent "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
        $html = $response.Content

        # 4. Regex Extraction
        # Pattern: "URL" followed closely by TIMESTAMP (13 digits)
        # We use a non-greedy match to bridge the gap.
        
        Write-Host "Parsing photos and dates..." -ForegroundColor Gray
        
        $pattern = '"(https:\/\/[^"]+googleusercontent\.com\/[^"]+)".{1,300}?,(\d{13})'
        $matches = [regex]::Matches($html, $pattern)

        $photoDataList = @()

        foreach ($m in $matches) {
            $rawUrl = $m.Groups[1].Value
            $ts = $m.Groups[2].Value
            
            # Cleaning URL
            $rawUrl = $rawUrl -replace '\\u003d', '='
            $rawUrl = $rawUrl -replace '\\', ''
            
            # Format Date
            $dateStr = ""
            if ($ts) {
                # Time is in ms
                try {
                    $dateObj = [DateTimeOffset]::FromUnixTimeMilliseconds($ts).DateTime
                    # Format: "January 01, 2024"
                    $dateStr = $dateObj.ToString("MMMM dd, yyyy")
                }
                catch {
                    Write-Warning "Failed to parse timestamp: $ts"
                }
            }

            # High Res URL
            # Strip existing size params if any
            $baseUrl = $rawUrl -replace '=w\d+-h\d+.*', '' -replace '=s\d+.*', ''
            $finalUrl = "$baseUrl=w1920-h1080"
            
            $photoDataList += @{
                url  = $finalUrl
                date = $dateStr
            }
        }

        # Deduplicate
        $uniquePhotos = @{}
        foreach ($p in $photoDataList) {
            if (-not $uniquePhotos.ContainsKey($p.url)) {
                $uniquePhotos[$p.url] = $p
            }
        }
        $finalList = $uniquePhotos.Values | Sort-Object date -Descending

        if ($finalList.Count -eq 0) {
            Write-Warning "No photos found!"
            return
        }

        Write-Host "Found $($finalList.Count) photos." -ForegroundColor Green

                        # 5. Atomic Update Logic
        $photosJsPath = Join-Path $PSScriptRoot "photos.js"
        $tempJsPath = Join-Path $PSScriptRoot "photos.temp.js"
        
        # Write to temp file (JS Format)
        $jsonString = $finalList | ConvertTo-Json -Depth 4 -Compress
        $jsContent = "window.PHOTOS = $jsonString;"
        $jsContent | Set-Content $tempJsPath -Encoding UTF8
        
        # Compare (Always update if we changed logic, but hash check is good for routine runs)
        $shouldUpdate = $true
        if (Test-Path $photosJsPath) {
            $currentHash = (Get-FileHash $photosJsPath).Hash
            $newHash = (Get-FileHash $tempJsPath).Hash
            if ($currentHash -eq $newHash) {
                $shouldUpdate = $false
                Write-Host "Photos have not changed." -ForegroundColor Gray
                Remove-Item $tempJsPath -Force
            }
        }
        
        if ($shouldUpdate) {
            Move-Item $tempJsPath $photosJsPath -Force
            Write-Host "Updated photos.js with new content." -ForegroundColor Green
        }

        Write-Host "Done!" -ForegroundColor Cyan
        Start-Sleep -Seconds 3
    }
    catch {
        Write-Error "An error occurred: $_"
        Read-Host "Press Enter to exit..."
    }
}

Update-DashboardPhotos


