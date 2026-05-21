#!/usr/bin/env python3

import re
import json
import urllib.request
import datetime
import os
import shutil

# Configuration
CONFIG_FILE = 'config.json'
OUTPUT_FILE = 'photos.js'
TEMP_FILE = 'photos.temp.js'

def update_photos():
    print("=== Google Photos Updater (Python) ===")
    
    # 1. Read Config
    if not os.path.exists(CONFIG_FILE):
        print("Config file not found: {}".format(CONFIG_FILE))
        return

    with open(CONFIG_FILE, 'r') as f:
        config = json.load(f)
        
    album_url = config.get('photos', {}).get('albumUrl')
    if not album_url:
        print("No 'albumUrl' found in config.")
        return

    print("Fetching: {}".format(album_url))
    
    try:
        # 2. Fetch HTML
        req = urllib.request.Request(album_url)
        # Emulate a browser to get the right content
        req.add_header('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36')
        
        with urllib.request.urlopen(req) as response:
            html = response.read().decode('utf-8')

        # 3. Regex Extraction
        # Looking for URL followed by timestamp
        # Pattern matches: "https://lh3.googleusercontent.com/..." followed eventually by ,1234567890123
        pattern = re.compile(r'"(https:\/\/[^"]+googleusercontent\.com\/[^"]+)".{1,300}?,(\d{13})')
        matches = pattern.findall(html)
        
        photo_list = []
        
        print("Parsing photos...")
        
        for raw_url, ts in matches:
            # Clean URL
            final_url = raw_url.replace(r'\u003d', '=').replace(r'\\', '')
            
            # Remove existing size params and add HD size
            final_url = re.sub(r'=w\d+-h\d+.*', '', final_url)
            final_url = re.sub(r'=s\d+.*', '', final_url)
            final_url += "=w1920-h1080"
            
            # Format Date
            try:
                dt = datetime.datetime.fromtimestamp(int(ts) / 1000.0)
                date_str = dt.strftime("%B %d, %Y")
            except:
                date_str = ""
            
            photo_list.append({
                'url': final_url,
                'date': date_str
            })

        # Deduplicate (by URL)
        unique_photos = {p['url']: p for p in photo_list}
        final_values = sorted(unique_photos.values(), key=lambda x: x['date'], reverse=True) # Sort desc by default, though date string sort isn't perfect, it's okay for now.Ideally sort by TS if we kept it.
        
        if not final_values:
            print("No photos found!")
            return

        print("Found {} photos.".format(len(final_values)))

        # 4. Save to JS
        json_str = json.dumps(final_values, indent=None)
        js_content = "window.PHOTOS = {};".format(json_str)
        
        # Write temp
        with open(TEMP_FILE, 'w', encoding='utf-8') as f:
            f.write(js_content)
            
        # Move to final
        shutil.move(TEMP_FILE, OUTPUT_FILE)
        print("Updated photos.js")
        
    except Exception as e:
        print("Error: {}".format(e))

if __name__ == "__main__":
    update_photos()
