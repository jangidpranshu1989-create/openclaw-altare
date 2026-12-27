# OpenClaw on Altare (WhatsApp)

OpenClaw packaged for **Altare Docker Apps**: always on, fixed `https://<name>.go.altare.global`,
WhatsApp link, memory and settings kept in `/data` across restarts and redeploys.

Image: `ghcr.io/jangidpranshu1989-create/openclaw-altare:latest` (built and tested by GitHub Actions on every push).

## Altare app settings (New app → Docker image)

| Field | Value |
|--|--|
| Image | `ghcr.io/jangidpranshu1989-create/openclaw-altare:latest` |
| Port | `18789` |
| Data folder | `/data` |
| Start command | leave empty |
| Size | 2 GB memory or more |

## Variables

| Name | Required | Value |
|--|--|--|
| `OPENCLAW_GATEWAY_TOKEN` | yes | 32+ random characters. This is your dashboard password. |
| one AI key | yes | `GEMINI_API_KEY`, `GROQ_API_KEY`, `NVIDIA_API_KEY`, `OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY` or `OPENAI_API_KEY` |
| `WHATSAPP_ALLOW_FROM` | yes | Your WhatsApp number with country code, e.g. `+919876543210` (comma separated for more) |
| `WHATSAPP_SELF_CHAT` | optional | `1` if the bot is linked to your own personal number (you chat in "Message yourself") |
| `OPENCLAW_MODEL` | optional | Override the model, e.g. `google/gemini-4-carbon`, `groq/openai/gpt-oss-120b` |
| `OPENCLAW_MODEL_FALLBACKS` | optional | Comma separated fallback models |

## Link WhatsApp

1. Open `https://<app-name>.go.altare.global`, paste `OPENCLAW_GATEWAY_TOKEN` in Settings and connect.
   (Browsers that sign in with the token are approved automatically; set `AUTO_APPROVE_DEVICES=0` to turn that off.)
2. Channels → WhatsApp → Link / Show QR.
3. On the phone with the bot's WhatsApp: **Settings → Linked devices → Link a device**, scan the QR.
   The QR has to be shown on a second screen (laptop, tablet or another phone).
4. Send "Hi" from your number. Done.

Use a separate WhatsApp number for the bot if you can: WhatsApp may ban numbers that behave like bots.

## Upgrade

Change `ARG OPENCLAW_VERSION` in `Dockerfile`, push, wait for the workflow, then redeploy the app in Altare
(or turn on **Update automatically** in Settings → Image).
