[← Back to README](../README.md) · [Installation](installation.md) · [Usage & Options](usage-and-options.md) · **Notifications** · [Advanced Features](advanced-features.md) · [Troubleshooting](troubleshooting.md)

# Email & 3rd-Party Notifications

The script can send detailed email reports, push alerts to 100+ messaging services, and report job status/duration to Healthchecks.io. Important messages are also logged to syslog.

---

## Standard Email (`mailx`)

By default, the script sends formatted HTML email reports using `mailx`. If you do not want standard emails and prefer another method (such as Apprise), leave these fields empty.

| Option | Default | Description |
| :--- | :--- | :--- |
| `EMAIL_ADDRESS` | `"destination-email-goes-here"` | Recipient email address. |
| `FROM_EMAIL_ADDRESS` | `"sender-email-goes-here"` | Sender email address. |

> [!TIP]
> If your distribution does not include `mailx` or `sendmail`, use [Apprise Email](#apprise-email) instead.

---

## Apprise Notifications

[Apprise](https://github.com/caronc/apprise) supports 100+ notification services (Telegram, Discord, Slack, Gotify, Amazon SNS, etc.). Configuration examples are available in the [Apprise Wiki](https://github.com/caronc/apprise/wiki).

The script notifies when a job starts, completes, or fails, and can optionally attach the full report when a warning occurs.

| Option | Default | Description |
| :--- | :--- | :--- |
| `APPRISE` | `0` | Set to `1` to enable Apprise notifications. |
| `APPRISE_URL` | `()` | Array of one or more Apprise service URLs separated by spaces. |
| `APPRISE_ATTACH` | `0` | Set to `1` to attach the full output log when a warning is issued (supported by select services). |
| `APPRISE_ON_ERROR_ONLY` | `0` | Set to `1` to suppress Apprise job start/success notifications on successful runs (warnings and errors are still sent). Does not affect `APPRISE_EMAIL` or service notifications (`SMART_LOG_NOTIFY`, `SNAP_STATUS_NOTIFY`, `CHECK_UPDATES`). |

**Example:**
```bash
APPRISE_URL=("discord://<your-webhook-url>" "tgram://<your-bot-token-here>/<your-chat-id-here>")
```

> [!NOTE]
> On Debian/Ubuntu, Apprise is installed automatically via `pipx` on the first run. When installed for the first time, the script will exit and ask you to restart it once so `pipx` PATH changes take effect.

---

## Apprise Email

If your system lacks `mailx` or `sendmail`, Apprise can deliver email reports directly over SMTP or public mail providers (Gmail, Outlook, etc.). This works independently of `APPRISE=1`.

| Option | Default | Description |
| :--- | :--- | :--- |
| `APPRISE_EMAIL` | `0` | Set to `1` to send email reports via Apprise. |
| `APPRISE_EMAIL_ATTACH` | `0` | Set to `1` to attach the full report when a warning is issued. |
| `APPRISE_EMAIL_URL` | `''` | Apprise email URL (see [Apprise Email docs](https://github.com/caronc/apprise/wiki/Notify_email)). |

**Example (custom SMTP):**
```bash
APPRISE_EMAIL_URL='mailtos://_?user=senderusername@domain.com&pass=mySuperSafePWD!&smtp=smtp.mymailserver.com&from=sender@domain.com&to=recipient@gmail.com'
```

---

## Healthchecks.io

[Healthchecks.io](https://healthchecks.io) tracks execution time, job status, and missed schedules.

- The script pings Healthchecks.io when it **starts** and when it **finishes**.
- If the run ends with **`COMPLETED`**, it reports **UP**.
- If the run ends with **`WARNING`** (e.g., breached thresholds or failure), it reports **DOWN**.

| Option | Default | Description |
| :--- | :--- | :--- |
| `HEALTHCHECKS` | `0` | Set to `1` to enable Healthchecks.io integration. |
| `HEALTHCHECKS_ID` | `"your-uuid-here"` | Your Healthchecks check UUID (not the full URL). |
| `HEALTHCHECKS_URL` | `"https://hc-ping.com/"` | Ping endpoint URL. Change (with trailing slash) if self-hosting. |

---

## Native Telegram & Discord

Native Telegram and Discord integrations send a concise execution summary (not the full email report). For richer features and attachments, [Apprise](#apprise-notifications) is recommended.

| Option | Default | Description |
| :--- | :--- | :--- |
| `TELEGRAM` | `0` | Set to `1` to enable native Telegram notifications. |
| `TELEGRAM_TOKEN` | `"your-token-here"` | Bot API token from `@botfather`. |
| `TELEGRAM_CHAT_ID` | `"your-chat-id-here"` | Target chat ID (e.g., via `@getidsbot`). |
| `DISCORD` | `0` | Set to `1` to enable native Discord notifications. |
| `DISCORD_WEBHOOK_URL` | `"your-webhook-url"` | Discord channel webhook URL. |

### Including SMART & Array Status in Notifications

You can also forward `snapraid smart` and `snapraid status` summaries to Apprise, Telegram, and Discord:

| Option | Default | Description |
| :--- | :--- | :--- |
| `SMART_LOG_NOTIFY` | `0` | Set to `1` to send the SnapRAID SMART report via configured notification services. |
| `SNAP_STATUS_NOTIFY` | `0` | Set to `1` to send the SnapRAID status output via configured notification services. |

---

## Notification Hook (Deprecated)

> [!WARNING]
> `HOOK_NOTIFICATION` is **deprecated** and superseded by [Apprise](#apprise-notifications).

`HOOK_NOTIFICATION` invokes a custom script or alternative mail binary instead of `mailx`, passing the subject as `$1` and the body as `$2`. `$CURRENT_DIR` can be used to reference the script's directory.

---

| ← Previous | Home | Next → |
| :--- | :---: | ---: |
| [Usage & Options](usage-and-options.md) | [README](../README.md) | [Advanced Features](advanced-features.md) |
