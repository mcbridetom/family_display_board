#!/usr/bin/env python3

import json
import urllib.request
import urllib.error
import re
import datetime
import calendar
import os
import time

# Configuration
CONFIG_FILE = 'config.json'
OUTPUT_FILE = 'calendar_data.js'
DAYS_TO_SCAN = 30

def load_config():
    if not os.path.exists(CONFIG_FILE):
        print("Error: {} not found!".format(CONFIG_FILE))
        return None
    with open(CONFIG_FILE, 'r') as f:
        return json.load(f)

def parse_ics_datetime(dt_str):
    """Parses ICS datetime string into a datetime object."""
    try:
        # Check for Z suffix (UTC)
        if dt_str.endswith('Z'):
            dt = datetime.datetime.strptime(dt_str, "%Y%m%dT%H%M%SZ")
            # Convert to local time (naive approach for standard lib simplicity, 
            # ideally use pytz or timezone aware objects)
            # For this script, we'll keep it simple and strip TZ info for comparison 
            # or treat as local if no Z. 
            # If Z is present, it's UTC. We want local board time.
            # A simple offset adjustment:
            now = datetime.datetime.now()
            utcnow = datetime.datetime.utcnow()
            offset = now - utcnow
            return dt + offset
        
        # Handle Value=DATE (YYYYMMDD)
        if len(dt_str) == 8:
             return datetime.datetime.strptime(dt_str, "%Y%m%d")

        # Standard format
        if 'T' in dt_str:
            return datetime.datetime.strptime(dt_str[:15], "%Y%m%dT%H%M%S")
            
        return None
    except ValueError:
        return None

def expand_recurrence(event, start_date, end_date):
    """Expands ephemeral events based on RRULE."""
    events = []
    
    dt_start = event['start']
    rrule = event.get('rrule', {})
    
    if not rrule:
        if start_date <= dt_start <= end_date:
            events.append(dt_start)
        return events

    freq = rrule.get('FREQ')
    interval = int(rrule.get('INTERVAL', 1))
    count = int(rrule.get('COUNT', 999999))
    until_str = rrule.get('UNTIL')
    until = parse_ics_datetime(until_str) if until_str else end_date.replace(hour=23, minute=59, second=59)
    
    # Cap until at scan end date if it's further out
    if until > end_date:
        until = end_date

    current = dt_start
    occurrences = 0

    while current <= until and occurrences < count:
        if current >= start_date:
            events.append(current)
        
        occurrences += 1
        
        # Calculate next occurrence
        if freq == 'DAILY':
            current += datetime.timedelta(days=interval)
        elif freq == 'WEEKLY':
            current += datetime.timedelta(weeks=interval)
        elif freq == 'MONTHLY':
            # Add months logic (rough approximation for simple cases)
            month = current.month - 1 + interval
            year = current.year + month // 12
            month = month % 12 + 1
            day = min(current.day, calendar.monthrange(year, month)[1])
            current = current.replace(year=year, month=month, day=day)
        elif freq == 'YEARLY':
            current = current.replace(year=current.year + interval)
        else:
            break # Unsupported freq
            
    return events

def fetch_and_parse_calendars():
    config = load_config()
    if not config:
        return

    today = datetime.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
    scan_end = today + datetime.timedelta(days=DAYS_TO_SCAN)
    
    print("Scanning from {} to {}".format(today, scan_end))

    all_display_events = []

    for cal in config.get('calendars', []):
        print("Fetching {}...".format(cal['name']))
        try:
            req = urllib.request.Request(cal['url'])
            # Add user agent to avoid 403s from some cal providers
            req.add_header('User-Agent', 'Mozilla/5.0') 
            with urllib.request.urlopen(req) as response:
                content = response.read().decode('utf-8')
                
            lines = content.splitlines()
            events = []
            in_event = False
            current_event = {}
            
            for line in lines:
                if line == 'BEGIN:VEVENT':
                    in_event = True
                    current_event = {'raw': ''}
                    continue
                
                if line == 'END:VEVENT':
                    in_event = False
                    
                    # Process completed event
                    raw = current_event['raw']
                    
                    # Extract Summary
                    m_sum = re.search(r'SUMMARY:(.*)', raw)
                    summary = m_sum.group(1).strip() if m_sum else "No Title"
                    
                    # Extract Start
                    # Matches DTSTART;TZID=...:20230101T000000 or DTSTART:20230101T000000
                    m_dt = re.search(r'DTSTART(?:;.*?)?:([0-9TZr]+)', raw)
                    if m_dt:
                        dt_start = parse_ics_datetime(m_dt.group(1).strip())
                        if dt_start:
                            current_event['start'] = dt_start
                            current_event['summary'] = summary
                            current_event['is_all_day'] = len(m_dt.group(1).strip()) == 8
                            
                            # Extract RRULE
                            m_rrule = re.search(r'RRULE:(.*)', raw)
                            if m_rrule:
                                rrule_str = m_rrule.group(1).strip()
                                rrule_ctx = {}
                                for part in rrule_str.split(';'):
                                    if '=' in part:
                                        k, v = part.split('=')
                                        rrule_ctx[k] = v
                                current_event['rrule'] = rrule_ctx
                            
                            events.append(current_event)
                    
                    continue

                if in_event:
                    current_event['raw'] += line + "\n"

            # Expand Events
            for ev in events:
                instances = expand_recurrence(ev, today, scan_end)
                for inst in instances:
                    # Time formatting
                    if ev.get('is_all_day'):
                        time_str = "All Day"
                    else:
                        time_str = inst.strftime("%H:%M")
                    
                    all_display_events.append({
                        'Date': inst,
                        'Time': time_str,
                        'Title': ev['summary'],
                        'Color': cal.get('color', '#fff'),
                        'SortKey': inst
                    })

        except Exception as e:
            print("Error processing calendar {}: {}".format(cal['name'], e))

    # Group by Date
    all_display_events.sort(key=lambda x: x['SortKey'])
    
    # Filter only future/today events within range (double check)
    filtered = [e for e in all_display_events if today <= e['Date'] <= scan_end]
    
    # Grouping
    grouped_data = {}
    for e in filtered:
        d_key = e['Date'].strftime("%Y-%m-%d")
        if d_key not in grouped_data:
            grouped_data[d_key] = []
        grouped_data[d_key].append(e)

    # Format for JS
    final_output = []
    
    # Get sorted unique dates
    sorted_dates = sorted(grouped_data.keys())
    
    # Take first 15 days
    for d_str in sorted_dates[:15]:
        dt = datetime.datetime.strptime(d_str, "%Y-%m-%d")
        
        label = dt.strftime("%b %a")
        day_num = dt.strftime("%d")
        
        day_events = []
        for ev in grouped_data[d_str]:
            day_events.append({
                'title': ev['Title'],
                'time': ev['Time'],
                'color': ev['Color']
            })
            
        final_output.append({
            'dateStr': d_str,
            'dayNum': day_num,
            'dayLabel': label,
            'events': day_events
        })
        
    # Fallback if empty
    if not final_output:
        final_output.append({
            'dateStr': today.strftime("%Y-%m-%d"),
            'dayNum': today.strftime("%d"),
            'dayLabel': "Today",
            'events': []
        })

    # Write JS
    json_str = json.dumps(final_output, indent=None) # Compact
    js_content = "window.CALENDAR_DATA_SOURCE = {};".format(json_str)
    
    with open(OUTPUT_FILE, 'w', encoding='utf-8') as f:
        f.write(js_content)
        
    print("Successfully saved {} days to {}".format(len(final_output), OUTPUT_FILE))

if __name__ == "__main__":
    fetch_and_parse_calendars()
