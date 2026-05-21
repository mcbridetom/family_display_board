# Cron Job Setup Guide

To ensure your dashboard stays up-to-date, you can use `cron` on your Unix/Linux system (e.g., Raspberry Pi) to run the update scripts automatically.

## Prerequisites

1.  **Python 3**: Ensure Python 3 is installed (`python3 --version`).
2.  **Scripts**: Ensure `update_calendars.py`, `update_photos.py`, and `config.json` are in the same directory (e.g., `/home/pi/dashboard`).
3.  **Permissions**: Ensure the scripts are executable or readable.

## Setting up Crontab

1.  Open the crontab editor:
    ```bash
    crontab -e
    ```

2.  Add the following lines to the end of the file. This will run the scripts every hour.

    > **Note**: Adjust `/home/pi/dashboard` to the actual path where you placed your scripts.

    ```bash
    # Update Calendars every hour at the top of the hour
    0 * * * * cd /home/pi/dashboard && /usr/bin/python3 update_calendars.py >> /home/pi/dashboard/cron_log.txt 2>&1

    # Update Photos every hour at 30 minutes past the hour
    30 * * * * cd /home/pi/dashboard && /usr/bin/python3 update_photos.py >> /home/pi/dashboard/cron_log.txt 2>&1
    ```

3.  Save and exit (usually `Ctrl+X`, then `Y`, then `Enter` if using nano).

## Verify Cron

To check if your cron jobs are scheduled correctly, run:

```bash
crontab -l
```

## Troubleshooting

-   **Logs**: Output is redirected to `cron_log.txt`. Check this file if updates aren't happening.
-   **Paths**: Always use absolute paths in cron (e.g., `/usr/bin/python3` instead of just `python3`).
-   **Timezone**: Cron runs based on the system time. Check `date` to ensure your system timezone is correct.
