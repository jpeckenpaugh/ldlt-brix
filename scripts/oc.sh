#!/bin/sh
# Minimal OpenCode chat client for the BusyBox Linux appliance.
#
# It posts each turn to the host localhost relay, which adds the OpenCode API
# key and x-opencode-session headers before calling deepseek-v4.1-flash.
#
# Override with:
#   OC_MODEL      default deepseek-v4.1-flash
#   OC_TRANSPORT  default stream (stream|http); stream reads the relay's
#                 NDJSON streaming endpoint and prints deltas as they arrive
#   OC_RELAY_URL  default http://10.0.2.2:8765/relay/go/openai/v1/chat/completions
#   OC_STREAM_URL default http://10.0.2.2:8765/relay/stream/go/openai/v1/chat/completions
#   OC_SESSION    default appliance-1
#   OC_TIMEOUT    default 900 (busybox wget -T is guest-clock seconds; the
#                 deterministic guest clock runs ~40x faster than wall time)

MODEL="${OC_MODEL:-deepseek-v4.1-flash}"
TRANSPORT="${OC_TRANSPORT:-stream}"
RELAY_URL="${OC_RELAY_URL:-http://10.0.2.2:8765/relay/go/openai/v1/chat/completions}"
STREAM_URL="${OC_STREAM_URL:-http://10.0.2.2:8765/relay/stream/go/openai/v1/chat/completions}"
SESSION="${OC_SESSION:-appliance-1}"
TIMEOUT="${OC_TIMEOUT:-900}"

TMP=${TMPDIR:-/tmp}
HIST=$(mktemp "$TMP/oc-history.XXXXXX") || exit 1
REQ=$(mktemp "$TMP/oc-request.XXXXXX") || exit 1
RESP=$(mktemp "$TMP/oc-response.XXXXXX") || exit 1
RAW=$(mktemp "$TMP/oc-raw.XXXXXX") || exit 1

cleanup() {
    rm -f "$HIST" "$REQ" "$RESP" "$RAW"
}
trap cleanup EXIT HUP INT TERM

json_escape() {
    printf '%s' "$1" | sed \
        -e 's/\\/\\\\/g' \
        -e 's/"/\\"/g' \
        -e 's/	/\\t/g'
}

build_request() {
    user_json=$1
    printf '{"model":"%s","messages":[' "$MODEL" > "$REQ"
    first=1
    while IFS= read -r msg; do
        [ -z "$msg" ] && continue
        if [ "$first" -eq 1 ]; then
            first=0
        else
            printf ',' >> "$REQ"
        fi
        printf '%s' "$msg" >> "$REQ"
    done < "$HIST"
    if [ "$first" -eq 0 ]; then
        printf ',' >> "$REQ"
    fi
    printf '{"role":"user","content":"%s"}]}' "$user_json" >> "$REQ"
}

# Extract the raw JSON string value of the first "content":"..." field.
extract_content() {
    busybox awk '
    {
        s = $0
        key = "\"content\":\""
        p = index(s, key)
        if (p == 0) exit 1
        i = p + length(key)
        n = length(s)
        out = ""
        esc = 0
        for (; i <= n; i++) {
            c = substr(s, i, 1)
            if (esc) {
                out = out "\\" c
                esc = 0
            } else if (c == "\\") {
                esc = 1
            } else if (c == "\"") {
                break
            } else {
                out = out c
            }
        }
        if (i > n) exit 1
        printf "%s", out
    }' "$1"
}

json_unescape() {
    busybox awk '
    function hv(h,   c, v, i) {
        v = 0
        h = tolower(h)
        for (i = 1; i <= length(h); i++) {
            c = index("0123456789abcdef", substr(h, i, 1)) - 1
            if (c < 0) return -1
            v = v * 16 + c
        }
        return v
    }
    {
        s = $0
        n = length(s)
        out = ""
        for (i = 1; i <= n; i++) {
            c = substr(s, i, 1)
            if (c != "\\") {
                out = out c
                continue
            }
            i++
            if (i > n) break
            c = substr(s, i, 1)
            if (c == "n") out = out "\n"
            else if (c == "t") out = out "\t"
            else if (c == "r") out = out "\r"
            else if (c == "\"") out = out "\""
            else if (c == "\\") out = out "\\"
            else if (c == "/") out = out "/"
            else if (c == "u") {
                cp = hv(substr(s, i + 1, 4))
                i += 4
                if (cp >= 0 && cp < 128) {
                    out = out sprintf("%c", cp)
                } else if (cp >= 128 && cp < 2048) {
                    out = out sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
                } else if (cp >= 2048 && cp < 65536) {
                    out = out sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int((cp / 64) % 64), 128 + cp % 64)
                } else {
                    out = out "?"
                }
            } else {
                out = out c
            }
        }
        printf "%s", out
    }' "$1"
}

stream_response() {
    wget -q -T "$TIMEOUT" -O - \
        --header='Content-Type: application/json' \
        --header="x-opencode-session: $SESSION" \
        --post-file="$REQ" \
        "$STREAM_URL" | busybox awk -v out="$RAW" '
    function hv(h,   c, v, i) {
        v = 0
        h = tolower(h)
        for (i = 1; i <= length(h); i++) {
            c = index("0123456789abcdef", substr(h, i, 1)) - 1
            if (c < 0) return -1
            v = v * 16 + c
        }
        return v
    }
    function extract_raw(s, start,   i, n, c, esc, o) {
        n = length(s)
        o = ""
        esc = 0
        for (i = start; i <= n; i++) {
            c = substr(s, i, 1)
            if (esc) {
                o = o "\\" c
                esc = 0
            } else if (c == "\\") {
                esc = 1
            } else if (c == "\"") {
                break
            } else {
                o = o c
            }
        }
        return o
    }
    function field(s, key,   p, pat) {
        pat = "\"" key "\":\""
        p = index(s, pat)
        if (p == 0) return ""
        return extract_raw(s, p + length(pat))
    }
    function decode(s,   i, n, c, o, cp, raw) {
        n = length(s)
        o = ""
        for (i = 1; i <= n; i++) {
            c = substr(s, i, 1)
            if (c != "\\") {
                o = o c
                continue
            }
            i++
            if (i > n) break
            c = substr(s, i, 1)
            if (c == "n") o = o "\n"
            else if (c == "t") o = o "\t"
            else if (c == "r") o = o "\r"
            else if (c == "\"") o = o "\""
            else if (c == "\\") o = o "\\"
            else if (c == "/") o = o "/"
            else if (c == "u") {
                cp = hv(substr(s, i + 1, 4))
                i += 4
                if (cp >= 0 && cp < 128) {
                    o = o sprintf("%c", cp)
                } else if (cp >= 128 && cp < 2048) {
                    o = o sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
                } else if (cp >= 2048 && cp < 65536) {
                    o = o sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int((cp / 64) % 64), 128 + cp % 64)
                } else {
                    o = o "?"
                }
            } else {
                o = o c
            }
        }
        return o
    }
    {
        type = field($0, "type")
        if (type == "delta") {
            text = decode(field($0, "text"))
            printf "%s", text
            fflush()
        } else if (type == "complete") {
            content = field($0, "content")
            printf "%s", content > out
            close(out)
            done = 1
        } else if (type == "error") {
            message = decode(field($0, "message"))
            printf "\noc: stream error: %s\n", message > "/dev/stderr"
            failed = 1
        }
    }
    END {
        if (!done || failed) exit 1
    }'
}

printf 'oc chat — model=%s session=%s transport=%s\n' "$MODEL" "$SESSION" "$TRANSPORT"
printf 'Commands: /clear (reset history), /quit (or Ctrl-D) to exit.\n'

while :; do
    printf 'you> '
    if ! IFS= read -r line; then
        printf '\n'
        break
    fi

    case "$line" in
        '')
            continue
            ;;
        /quit|/exit|quit|exit)
            break
            ;;
        /clear)
            : > "$HIST"
            printf 'history cleared\n'
            continue
            ;;
        /help)
            printf 'Type a message and press Enter. /clear resets history, /quit exits.\n'
            continue
            ;;
    esac

    raw_user=$(json_escape "$line")
    build_request "$raw_user"

    printf 'waiting...\n'
    case "$TRANSPORT" in
        stream|sse|wss)
            : > "$RAW"
            printf 'oc> '
            stream_response
            rc=$?
            printf '\n'
            if [ "$rc" -ne 0 ]; then
                printf 'stream request failed (wget/stream exit %s)\n' "$rc" >&2
                continue
            fi
            raw_assistant=$(cat "$RAW")
            ;;
        *)
            wget -q -T "$TIMEOUT" -O "$RESP" \
                --header='Content-Type: application/json' \
                --header="x-opencode-session: $SESSION" \
                --post-file="$REQ" \
                "$RELAY_URL"
            rc=$?
            if [ "$rc" -ne 0 ]; then
                printf 'request failed (wget exit %s)\n' "$rc" >&2
                if [ -s "$RESP" ]; then
                    printf 'response: '
                    cat "$RESP" >&2
                    printf '\n' >&2
                fi
                continue
            fi

            raw_assistant=$(extract_content "$RESP") || {
                printf 'could not parse response:\n' >&2
                cat "$RESP" >&2
                printf '\n' >&2
                continue
            }

            printf 'oc> '
            printf '%s' "$raw_assistant" > "$RAW"
            json_unescape "$RAW"
            printf '\n'
            ;;
    esac

    printf '{"role":"user","content":"%s"}\n' "$raw_user" >> "$HIST"
    printf '{"role":"assistant","content":"%s"}\n' "$raw_assistant" >> "$HIST"
done
