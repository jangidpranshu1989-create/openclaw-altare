#!/usr/bin/env bash
# Boot script for OpenClaw on Altare.
#  1. prepares /data (Altare's kept folder) for the "node" user
#  2. points the Gateway at Altare's port and public URL ($ALTARE_URL)
#  3. installs the WhatsApp plugin and applies WhatsApp/model settings from variables
#  4. approves Control UI browsers that already signed in with the gateway token
#  5. starts the Gateway as the "node" user
set -u
DATA="${OPENCLAW_DATA:-/data}"
PORT="${PORT:-${OPENCLAW_GATEWAY_PORT:-18789}}"
PUBLIC_URL="${PUBLIC_URL:-${ALTARE_URL:-}}"
export OPENCLAW_STATE_DIR="${OPENCLAW_STATE_DIR:-$DATA/.openclaw}"
export OPENCLAW_WORKSPACE_DIR="${OPENCLAW_WORKSPACE_DIR:-$DATA/workspace}"
export OPENCLAW_GATEWAY_PORT="$PORT"
export HOME="$DATA/home"
log() { echo "[altare-start] $*"; }

if [ -z "${OPENCLAW_GATEWAY_TOKEN:-}" ] || [ "${#OPENCLAW_GATEWAY_TOKEN}" -lt 24 ]; then
  log "ERROR: set OPENCLAW_GATEWAY_TOKEN (24+ random characters) in the app's variables. It is the dashboard password."
  exit 1
fi

mkdir -p "$OPENCLAW_STATE_DIR" "$OPENCLAW_WORKSPACE_DIR" "$HOME"
if [ "$(id -u)" = 0 ]; then
  chown -R node:node "$DATA" 2>/dev/null || true
  # Some hosts (Altare Docker Apps) block changing the group id. Use the first way
  # of switching to "node" that works here, otherwise keep running as root.
  AS_NODE=()
  for try in "setpriv --reuid=node --regid=node --init-groups --" \
             "setpriv --reuid=node --regid=node --clear-groups --" \
             "setpriv --reuid=node --"; do
    if $try true >/dev/null 2>&1; then read -r -a AS_NODE <<<"$try"; break; fi
  done
  [ ${#AS_NODE[@]} -eq 0 ] && log "cannot switch to the node user here; running as root"
else
  AS_NODE=()
fi
oc() { "${AS_NODE[@]}" env HOME="$HOME" node /app/openclaw.mjs "$@"; }

# A stale lock from a hard stop must not block the next start.
# Nothing else runs at boot, so the previous container's locks are always stale.
rm -rf "$OPENCLAW_STATE_DIR/tmp" 2>/dev/null || true
find "$OPENCLAW_STATE_DIR" -maxdepth 3 -name '*.lock' -delete 2>/dev/null || true

# Write one setting straight into openclaw.json (used when "config set" refuses a value
# it can't check offline, like a model id before the provider's live list is loaded).
jset() {
  "${AS_NODE[@]}" node -e '
    const fs=require("fs"),p=process.env.OPENCLAW_STATE_DIR+"/openclaw.json";
    let c={};try{c=JSON.parse(fs.readFileSync(p,"utf8"))}catch(e){}
    let o=c;const k=process.argv[1].split(".");
    for(const x of k.slice(0,-1)){if(typeof o[x]!=="object"||o[x]===null)o[x]={};o=o[x];}
    o[k[k.length-1]]=JSON.parse(process.argv[2]);
    fs.writeFileSync(p,JSON.stringify(c,null,2));' "$1" "$2"
}

# --- Gateway: Altare's port and HTTPS address
batch='[{"path":"gateway.mode","value":"local"},{"path":"gateway.bind","value":"lan"},{"path":"gateway.port","value":'"$PORT"'}'
if [ -n "$PUBLIC_URL" ]; then
  batch="$batch"',{"path":"gateway.publicOrigin","value":"'"${PUBLIC_URL%/}"'"}'
fi
# Altare's HTTPS proxy reaches the app from a private address; without this the
# gateway answers every request with 403 proxy_attribution_required.
TP="${TRUSTED_PROXIES:-127.0.0.1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10}"
tp=$(printf '%s' "$TP" | tr -d ' ' | awk -F, '{for(i=1;i<=NF;i++) if($i!="") printf "%s\"%s\"", (n++?",":""), $i}')
batch="$batch"',{"path":"gateway.trustedProxies","value":['"$tp"']}'
batch="$batch]"
oc config set --batch-json "$batch" >/dev/null 2>&1 || log "gateway settings failed (continuing)"

# --- WhatsApp plugin (kept in /data, so this runs once)
if ! oc plugins inspect whatsapp >/dev/null 2>&1; then
  log "installing the WhatsApp plugin (first boot only)"
  oc plugins install @openclaw/whatsapp --accept-capabilities >/dev/null 2>&1 \
    || oc plugins install npm:@openclaw/whatsapp --accept-capabilities 2>&1 | tail -5 \
    || log "WhatsApp plugin install failed"
fi

# Trust the WhatsApp plugin explicitly, otherwise the gateway ignores the channel.
oc config set plugins.entries.whatsapp.enabled true >/dev/null 2>&1 || jset plugins.entries.whatsapp.enabled true 2>/dev/null || true

# --- Groq is a separate provider plugin (Gemini, NVIDIA, OpenRouter, OpenAI, Anthropic are built in)
if [ -n "${GROQ_API_KEY:-}" ] && ! oc plugins inspect groq >/dev/null 2>&1; then
  log "installing the Groq provider plugin (first boot only)"
  oc plugins install @openclaw/groq-provider --accept-capabilities >/dev/null 2>&1 \
    || oc plugins install npm:@openclaw/groq-provider --accept-capabilities 2>&1 | tail -5 \
    || log "Groq plugin install failed"
fi

# --- Who may talk to the bot on WhatsApp.
# WHATSAPP_ALLOW_FROM: your number(s) with country code, comma separated, e.g. +919876543210
# WHATSAPP_SELF_CHAT=1 when the linked WhatsApp is your own personal number (chat with yourself).
if [ -n "${WHATSAPP_ALLOW_FROM:-}" ]; then
  nums=$(printf '%s' "$WHATSAPP_ALLOW_FROM" | tr -d ' ' | awk -F, '{for(i=1;i<=NF;i++) if($i!="") printf "%s\"%s\"", (n++?",":""), $i}')
  wa='[{"path":"channels.whatsapp.dmPolicy","value":"allowlist"},{"path":"channels.whatsapp.allowFrom","value":['"$nums"']},{"path":"channels.whatsapp.groupPolicy","value":"allowlist"},{"path":"channels.whatsapp.groupAllowFrom","value":['"$nums"']}'
  [ "${WHATSAPP_SELF_CHAT:-0}" = 1 ] && wa="$wa"',{"path":"channels.whatsapp.selfChatMode","value":true}'
  oc config set --batch-json "$wa]" >/dev/null 2>&1 || log "WhatsApp access settings failed"
fi

# --- Telegram: set TELEGRAM_BOT_TOKEN (from @BotFather) in the Altare env vars.
# TELEGRAM_ALLOW_FROM: numeric Telegram user id(s), comma separated. If unset, the first person
# who DMs the bot is approved once (TELEGRAM_AUTO_PAIR_FIRST=0 to disable), everyone else stays blocked.
if [ -n "${TELEGRAM_BOT_TOKEN:-}" ]; then
  oc plugins inspect telegram >/dev/null 2>&1 || oc plugins install @openclaw/telegram --accept-capabilities >/dev/null 2>&1 || true
  oc config set plugins.entries.telegram.enabled true >/dev/null 2>&1 || jset plugins.entries.telegram.enabled true 2>/dev/null || true
  tg='[{"path":"channels.telegram.enabled","value":true},{"path":"channels.telegram.botToken","value":"'"$TELEGRAM_BOT_TOKEN"'"},{"path":"channels.telegram.groupPolicy","value":"allowlist"}'
  # Keep "pairing" by default so users approved earlier stay approved; ids in
  # TELEGRAM_ALLOW_FROM are let in without a code. TELEGRAM_DM_POLICY=allowlist locks it to those ids.
  tg="$tg"',{"path":"channels.telegram.dmPolicy","value":"'"${TELEGRAM_DM_POLICY:-pairing}"'"}'
  if [ -n "${TELEGRAM_ALLOW_FROM:-}" ]; then
    ids=$(printf '%s' "$TELEGRAM_ALLOW_FROM" | tr -d ' ' | awk -F, '{for(i=1;i<=NF;i++) if($i!="") printf "%s\"%s\"", (n++?",":""), $i}')
    tg="$tg"',{"path":"channels.telegram.allowFrom","value":['"$ids"']}'
  fi
  oc config set --batch-json "$tg]" >/dev/null 2>&1 || log "Telegram settings failed"
  if [ -z "${TELEGRAM_ALLOW_FROM:-}" ] && [ "${TELEGRAM_AUTO_PAIR_FIRST:-1}" = 1 ] && [ ! -f "$OPENCLAW_STATE_DIR/.tg-owner-paired" ]; then
    (
      sleep 30
      while [ ! -f "$OPENCLAW_STATE_DIR/.tg-owner-paired" ]; do
        code=$(oc pairing list telegram --json 2>/dev/null | node -e '
          let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const j=JSON.parse(s);
          const a=Array.isArray(j)?j:(j.requests||j.pending||[]);const r=a[0];if(r)console.log(r.code||r.pairingCode||"")}catch(e){}})')
        if [ -n "$code" ] && oc pairing approve telegram "$code" >/dev/null 2>&1; then
          touch "$OPENCLAW_STATE_DIR/.tg-owner-paired"; log "approved the first Telegram user (owner)"
        fi
        sleep 5
      done
    ) &
  fi
fi

# --- Model: OPENCLAW_MODEL wins; otherwise pick one from the key you set.
model="${OPENCLAW_MODEL:-}"
if [ -z "$model" ]; then
  if   [ -n "${ANTHROPIC_API_KEY:-}" ];  then model="anthropic/claude-sonnet-5-6"
  elif [ -n "${OPENAI_API_KEY:-}" ];     then model=""
  elif [ -n "${OPENROUTER_API_KEY:-}" ]; then model="openrouter/auto"
  elif [ -n "${GEMINI_API_KEY:-}${GOOGLE_API_KEY:-}" ]; then model="google/gemini-4-carbon"
  elif [ -n "${GROQ_API_KEY:-}" ];       then model="groq/openai/gpt-oss-120b"
  elif [ -n "${NVIDIA_API_KEY:-}" ];     then model="nvidia/nvidia/nemotron-3-ultra-550b-a55b"
  fi
fi
if [ -n "$model" ]; then
  if out=$(oc config set --batch-json '[{"path":"agents.defaults.model.primary","value":"'"$model"'"}]' 2>&1); then
    log "model: $model"
  else
    jset agents.defaults.model.primary "\"$model\"" && log "model: $model (set directly)" \
      || log "could not set model $model: $(printf '%s' "$out" | tail -3)"
  fi
fi
# --- Lean prompt: Groq's free tier allows only ~8,000 tokens per request, and the full
# OpenClaw prompt (all tools + skills + workspace files) is bigger than that.
# OPENCLAW_LEAN=1 forces it, 0 turns it off; by default it is on for groq/ models.
lean="${OPENCLAW_LEAN:-}"
[ -z "$lean" ] && case "$model" in groq/*) lean=1 ;; *) lean=0 ;; esac
if [ "$lean" = 1 ]; then
  for kv in "tools.profile=\"${OPENCLAW_TOOLS_PROFILE:-minimal}\"" "agents.defaults.skills=[]" \
            "agents.defaults.bootstrapMaxChars=2000" "agents.defaults.bootstrapTotalMaxChars=4000"; do
    k=${kv%%=*}; v=${kv#*=}
    oc config set --batch-json '[{"path":"'"$k"'","value":'"$v"'}]' >/dev/null 2>&1 || jset "$k" "$v" 2>/dev/null \
      || log "could not set $k"
  done
  log "lean prompt on (tools profile: ${OPENCLAW_TOOLS_PROFILE:-minimal})"
fi
[ -n "${OPENCLAW_MODEL_FALLBACKS:-}" ] && oc config set --batch-json \
  '[{"path":"agents.defaults.model.fallbacks","value":['"$(printf '%s' "$OPENCLAW_MODEL_FALLBACKS" | tr -d ' ' | awk -F, '{for(i=1;i<=NF;i++) if($i!="") printf "%s\"%s\"", (n++?",":""), $i}')"']}]' >/dev/null 2>&1

chown -R node:node "$DATA" 2>/dev/null || true

# --- Altare has no shell into the container, so approve browser pairing requests here.
# A browser can only file a request after it signed in with OPENCLAW_GATEWAY_TOKEN.
# Turn off with AUTO_APPROVE_DEVICES=0.
if [ "${AUTO_APPROVE_DEVICES:-1}" = 1 ]; then
  (
    sleep 20
    while true; do
      ids=$(oc devices list --json 2>/dev/null | node -e '
        let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{
          const j=JSON.parse(s);const out=new Set();
          const walk=(v,k)=>{ if(Array.isArray(v)){ if(/pending|request/i.test(k||"")) v.forEach(x=>x&&x.requestId&&out.add(x.requestId)); v.forEach(x=>walk(x,k)); }
            else if(v&&typeof v==="object") for(const [kk,vv] of Object.entries(v)) walk(vv,kk); };
          walk(j,"");console.log([...out].join("\n"));}catch(e){}})')
      for id in $ids; do
        oc devices approve "$id" >/dev/null 2>&1 && log "approved browser pairing request $id"
      done
      sleep 5
    done
  ) &
fi

log "OpenClaw dashboard: ${PUBLIC_URL:-http://0.0.0.0:$PORT}  (sign in with OPENCLAW_GATEWAY_TOKEN)"
cd /app
exec "${AS_NODE[@]}" env HOME="$HOME" node /app/docker-entrypoint.mjs node openclaw.mjs gateway --bind lan --port "$PORT" --allow-unconfigured
