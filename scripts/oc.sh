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
#   OC_UI         default tui (tui|plain); plain is the original linear output
#   OC_AGENT      default 1; 1 enables the trusted coding-agent loop with
#                 shell/write_file/read_file/list_dir tools in OC_WORKDIR;
#                 set 0 for plain chat
#   OC_WORKDIR    default /root/work (default working directory for tools)
#   OC_TOOL_TIMEOUT default 300 (BusyBox timeout guest-clock seconds)
#   OC_MAX_TOOL_STEPS default 8
#   OC_RELAY_URL  default http://10.0.2.2:8765/relay/go/openai/v1/chat/completions
#   OC_STREAM_URL default http://10.0.2.2:8765/relay/stream/go/openai/v1/chat/completions
#   OC_SESSION    default appliance-1
#   OC_TIMEOUT    default 900 (busybox wget -T is guest-clock seconds; the
#                 deterministic guest clock runs ~40x faster than wall time)
#   OC_ROWS/OC_COLS optional terminal geometry override (default stty size/80x24)
#
# Interactive command: /shell drops into a shell in OC_WORKDIR; exit returns.

MODEL="${OC_MODEL:-deepseek-v4.1-flash}"
TRANSPORT="${OC_TRANSPORT:-stream}"
UI="${OC_UI:-tui}"
AGENT="${OC_AGENT:-1}"
case "$AGENT" in 0|off|false|no) AGENT=0 ;; *) AGENT=1 ;; esac
WORKDIR="${OC_WORKDIR:-/root/work}"
TOOL_TIMEOUT="${OC_TOOL_TIMEOUT:-300}"
MAX_TOOL_STEPS="${OC_MAX_TOOL_STEPS:-8}"
RELAY_URL="${OC_RELAY_URL:-http://10.0.2.2:8765/relay/go/openai/v1/chat/completions}"
STREAM_URL="${OC_STREAM_URL:-http://10.0.2.2:8765/relay/stream/go/openai/v1/chat/completions}"
SESSION="${OC_SESSION:-appliance-1}"
TIMEOUT="${OC_TIMEOUT:-900}"

SYSTEM_PROMPT="You are a coding agent inside a disposable BusyBox 1.38.0 Linux appliance (POSIX ash, not bash). You have full root shell access and are trusted. The workspace is $WORKDIR. To call tools, reply ONLY with one or more JSON objects, each on its own line and nothing else: {\"tool\":\"write_file\",\"path\":\"file\",\"content\":\"...\"} writes a file (path relative to workspace unless absolute), {\"tool\":\"read_file\",\"path\":\"file\"} reads a file, {\"tool\":\"list_dir\",\"path\":\".\"} lists a directory, and {\"tool\":\"shell\",\"command\":\"sh -n file.sh\"} runs a shell command in the workspace (stdout and stderr are returned). Never use XML/DSML tags or markdown code fences for tool calls. Tool objects in one reply are executed in order. When you are finished, reply with your final answer as plain text with no tool JSON object. Use BusyBox applets and sh (not bash). Use shell to verify your work, for example sh -n script.sh and piped test input. Keep tool commands and output concise."

TMP=${TMPDIR:-/tmp}
HIST=$(mktemp "$TMP/oc-history.XXXXXX") || exit 1
REQ=$(mktemp "$TMP/oc-request.XXXXXX") || exit 1
RESP=$(mktemp "$TMP/oc-response.XXXXXX") || exit 1
RAW=$(mktemp "$TMP/oc-raw.XXXXXX") || exit 1
MAIN_STATE=$(mktemp "$TMP/oc-main.XXXXXX") || exit 1
TEXT=$(mktemp "$TMP/oc-text.XXXXXX") || exit 1
TOOLS_DIR=$(mktemp -d "$TMP/oc-tools.XXXXXX") || exit 1
TOOL_OUT=$(mktemp "$TMP/oc-tool-out.XXXXXX") || exit 1
TOOL_RES=$(mktemp "$TMP/oc-tool-res.XXXXXX") || exit 1
TOOL_RESULT=$(mktemp "$TMP/oc-tool-result.XXXXXX") || exit 1

TUI_ACTIVE=0
TUI_MODE=plain
STATUS=idle
TURNS=0
AGENT_STEP=0
FOOTER_MSG=

mkdir -p "$WORKDIR" 2>/dev/null || true

json_escape() {
    printf '%s' "$1" | sed \
        -e 's/\\/\\\\/g' \
        -e 's/"/\\"/g' \
        -e 's/	/\\t/g'
}

json_escape_file() {
    busybox awk '
    function esc(s,   i, n, c, o) {
        n = length(s)
        o = ""
        for (i = 1; i <= n; i++) {
            c = substr(s, i, 1)
            if (c == "\\") o = o "\\\\"
            else if (c == "\"") o = o "\\\""
            else if (c == "\t") o = o "\\t"
            else if (c == "\r") o = o "\\r"
            else o = o c
        }
        return o
    }
    BEGIN { first = 1 }
    {
        if (!first) printf "\\n"
        printf "%s", esc($0)
        first = 0
    }' "$1"
}

build_request() {
    printf '{"model":"%s","messages":[' "$MODEL" > "$REQ"
    first=1
    if [ "$AGENT" = 1 ]; then
        sys_esc=$(json_escape "$SYSTEM_PROMPT")
        printf '{"role":"system","content":"%s"}' "$sys_esc" >> "$REQ"
        first=0
    fi
    while IFS= read -r msg; do
        [ -z "$msg" ] && continue
        if [ "$first" -eq 1 ]; then
            first=0
        else
            printf ',' >> "$REQ"
        fi
        printf '%s' "$msg" >> "$REQ"
    done < "$HIST"
    printf ']}' >> "$REQ"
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

# --- TUI layout ------------------------------------------------------------

tui_init() {
    [ "$UI" = "tui" ] || return 1
    tui_rows=24
    tui_cols=80
    if sz=$(stty size 2>/dev/null); then
        case "$sz" in
            *" "*)
                r=${sz%% *}
                c=${sz#* }
                case "$r" in ''|*[!0-9]*) ;; *) [ "$r" -ge 8 ] && tui_rows=$r ;; esac
                case "$c" in ''|*[!0-9]*) ;; *) [ "$c" -ge 50 ] && tui_cols=$c ;; esac
                ;;
        esac
    fi
    case "${OC_ROWS:-}" in ''|*[!0-9]*) ;; *) [ "$OC_ROWS" -ge 8 ] && tui_rows=$OC_ROWS ;; esac
    case "${OC_COLS:-}" in ''|*[!0-9]*) ;; *) [ "$OC_COLS" -ge 50 ] && tui_cols=$OC_COLS ;; esac

    if [ "$tui_cols" -lt 50 ] || [ "$tui_rows" -lt 10 ]; then
        return 1
    fi

    TUI_ROWS=$tui_rows
    TUI_COLS=$tui_cols
    SIDEBAR_W=${OC_SIDEBAR_WIDTH:-24}
    case "$SIDEBAR_W" in ''|*[!0-9]*) SIDEBAR_W=24 ;; esac
    if [ "$SIDEBAR_W" -lt 12 ]; then SIDEBAR_W=12; fi
    if [ "$SIDEBAR_W" -gt 32 ]; then SIDEBAR_W=32; fi
    if [ $((TUI_COLS - SIDEBAR_W - 3)) -lt 20 ]; then
        SIDEBAR_W=$((TUI_COLS - 23))
        [ "$SIDEBAR_W" -lt 12 ] && SIDEBAR_W=12
    fi

    MAIN_W=$((TUI_COLS - SIDEBAR_W - 3))
    SEP_COL=$((MAIN_W + 2))
    SIDEBAR_X=$((SEP_COL + 1))
    BODY_TOP=2
    BODY_BOTTOM=$((TUI_ROWS - 3))
    PANE_ROWS=$((BODY_BOTTOM - BODY_TOP + 1))
    BORDER_BOTTOM=$((TUI_ROWS - 2))
    DOCK_ROW=$((TUI_ROWS - 1))
    FOOTER_ROW=$TUI_ROWS
    MAIN_X=2

    MAIN_DASH=$(printf '%*s' "$MAIN_W" '' | tr ' ' '-')
    SIDE_DASH=$(printf '%*s' "$SIDEBAR_W" '' | tr ' ' '-')
    TUI_MODE=tui
    return 0
}

tui_move() {
    printf '\033[%s;%sH' "$1" "$2"
}

tui_enter() {
    TUI_ACTIVE=1
    printf '\033[?1049h\033[?25l\033[?7l\033[2J\033[H'
}

tui_exit() {
    if [ "$TUI_ACTIVE" = 1 ]; then
        printf '\033[0m\033[?7h\033[?25h\033[?1049l'
        TUI_ACTIVE=0
    fi
}

tui_draw_frame() {
    tui_move 1 1
    printf '\033[0m+%s+%s+' "$MAIN_DASH" "$SIDE_DASH"
    row=$BODY_TOP
    while [ "$row" -le "$BODY_BOTTOM" ]; do
        tui_move "$row" 1
        printf '|'
        tui_move "$row" "$SEP_COL"
        printf '|'
        tui_move "$row" "$TUI_COLS"
        printf '|'
        row=$((row + 1))
    done
    tui_move "$BORDER_BOTTOM" 1
    printf '+%s+%s+' "$MAIN_DASH" "$SIDE_DASH"
    tui_move "$DOCK_ROW" 1
    printf '\033[2K'
    tui_move "$FOOTER_ROW" 1
    printf '\033[2K'
}

tui_draw_sidebar() {
    busybox awk \
        -v top="$BODY_TOP" -v rows="$PANE_ROWS" -v x="$SIDEBAR_X" -v w="$SIDEBAR_W" \
        -v model="$MODEL" -v transport="$TRANSPORT" -v session="$SESSION" \
        -v status="$STATUS" -v turns="$TURNS" -v agent="$AGENT" '
    function L(idx, txt, st) { vals[idx] = txt; styles[idx] = st }
    BEGIN {
        st = "32"
        if (status == "waiting" || status == "streaming") st = "1;33"
        else if (status ~ /^tool/) st = "1;35"
        else if (status == "error") st = "1;31"
        mode = (agent == "1") ? "agent" : "chat"
        n = 0
        L(++n, "OPENCODE", "1;36")
        L(++n, "", "")
        L(++n, "mode", "2")
        L(++n, mode, "")
        L(++n, "model", "2")
        L(++n, model, "")
        L(++n, "transport", "2")
        L(++n, transport, "")
        L(++n, "session", "2")
        L(++n, session, "")
        L(++n, "status", "2")
        L(++n, status, st)
        L(++n, "turns", "2")
        L(++n, turns, "")
        L(++n, "/help", "2")
        L(++n, "/shell", "2")
        L(++n, "/clear", "2")
        L(++n, "/quit", "2")

        for (r = 1; r <= rows; r++) {
            text = (r in vals) ? vals[r] : ""
            style = (r in styles) ? styles[r] : ""
            if (length(text) > w) text = substr(text, 1, w)
            pad = w - length(text)
            if (pad < 0) pad = 0
            printf "\033[%d;%dH\033[0m", top + r - 1, x
            if (style != "") printf "\033[%sm", style
            printf "%s", text
            printf "\033[0m"
            for (p = 0; p < pad; p++) printf " "
        }
        printf "\033[0m"
    }'
}

tui_draw_footer() {
    busybox awk -v row="$FOOTER_ROW" -v cols="$TUI_COLS" -v status="$STATUS" -v msg="$FOOTER_MSG" 'BEGIN {
        if (msg != "") s = " " msg
        else s = " " status "  |  type a message; /shell; /help"
        if (length(s) > cols) s = substr(s, 1, cols)
        printf "\033[%d;1H\033[2K\033[7m%s", row, s
        for (i = length(s); i < cols; i++) printf " "
        printf "\033[0m"
    }'
}

tui_draw_prompt() {
    tui_move "$DOCK_ROW" 1
    printf '\033[2K\033[0m\033[1;36myou> \033[0m'
    printf '\033[?25h'
}

tui_clear_main() {
    busybox awk -v top="$BODY_TOP" -v rows="$PANE_ROWS" -v x="$MAIN_X" -v w="$MAIN_W" 'BEGIN {
        for (r = 0; r < rows; r++) {
            printf "\033[%d;%dH\033[0m", top + r, x
            for (c = 0; c < w; c++) printf " "
        }
        printf "\033[0m"
    }'
}

tui_add_main_file() {
    prefix=$1
    textfile=$2
    busybox awk \
        -v state="$MAIN_STATE" -v textfile="$textfile" -v prefix="$prefix" \
        -v top="$BODY_TOP" -v rows="$PANE_ROWS" -v mx="$MAIN_X" -v mw="$MAIN_W" '
    function add_line(s) {
        if (n >= rows) {
            for (j = 1; j < rows; j++) L[j] = L[j + 1]
            n = rows - 1
        }
        L[++n] = s
    }
    function flush_word(   w) {
        if (word == "") return
        w = word
        if (length(w) > mw) {
            while (length(w) > mw) {
                if (cur != "") { add_line(cur); cur = "" }
                add_line(substr(w, 1, mw))
                w = substr(w, mw + 1)
            }
            if (w == "") { word = ""; return }
        }
        if (cur == "") cur = w
        else if (length(cur) + 1 + length(w) <= mw) cur = cur " " w
        else { add_line(cur); cur = w }
        word = ""
    }
    function process_line(s,   i, len, c) {
        len = length(s)
        for (i = 1; i <= len; i++) {
            c = substr(s, i, 1)
            if (c == " " || c == "\t") {
                flush_word()
            } else {
                word = word c
            }
        }
    }
    BEGIN {
        n = 0
        while ((getline line < state) > 0) {
            if (n >= rows) {
                for (j = 1; j < rows; j++) L[j] = L[j + 1]
                n = rows - 1
            }
            L[++n] = line
        }
        close(state)
        cur = prefix
        word = ""
    }
    {
        process_line($0)
        flush_word()
        if (cur != "") { add_line(cur); cur = "" }
    }
    END {
        flush_word()
        if (cur != "") { add_line(cur); cur = "" }
        for (r = 1; r <= rows; r++) {
            text = (r <= n) ? L[r] : ""
            if (length(text) > mw) text = substr(text, 1, mw)
            printf "\033[%d;%dH\033[0m%s", top + r - 1, mx, text
            for (i = length(text); i < mw; i++) printf " "
        }
        printf "\033[0m"
        printf "" > state
        for (r = 1; r <= n; r++) print L[r] > state
        close(state)
    }' "$textfile"
}

# --- Streaming parser / renderer ------------------------------------------

stream_response() {
    tui_flag=0
    [ "$TUI_MODE" = tui ] && tui_flag=1
    wget -q -T "$TIMEOUT" -O - \
        --header='Content-Type: application/json' \
        --header="x-opencode-session: $SESSION" \
        --post-file="$REQ" \
        "$STREAM_URL" | busybox awk \
        -v out="$RAW" \
        -v tui="$tui_flag" \
        -v state="$MAIN_STATE" \
        -v top="$BODY_TOP" \
        -v rows="$PANE_ROWS" \
        -v mx="$MAIN_X" \
        -v mw="$MAIN_W" \
        -v prefix="oc>" '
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
    function decode(s,   i, n, c, o, cp) {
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
    function add_line(s) {
        if (n >= rows) {
            for (j = 1; j < rows; j++) L[j] = L[j + 1]
            n = rows - 1
        }
        L[++n] = s
    }
    function flush_word(   w) {
        if (word == "") return
        w = word
        if (length(w) > mw) {
            while (length(w) > mw) {
                if (cur != "") { add_line(cur); cur = "" }
                add_line(substr(w, 1, mw))
                w = substr(w, mw + 1)
            }
            if (w == "") { word = ""; return }
        }
        if (cur == "") cur = w
        else if (length(cur) + 1 + length(w) <= mw) cur = cur " " w
        else { add_line(cur); cur = w }
        word = ""
    }
    function feed(s,   i, len, c) {
        len = length(s)
        for (i = 1; i <= len; i++) {
            c = substr(s, i, 1)
            if (c == " " || c == "\t" || c == "\r") {
                flush_word()
            } else if (c == "\n") {
                flush_word()
                if (cur != "") { add_line(cur); cur = "" }
            } else {
                word = word c
            }
        }
    }
    function draw(   total, start, r, idx, text, p) {
        total = n + (cur != "" ? 1 : 0)
        start = total > rows ? total - rows + 1 : 1
        for (r = 1; r <= rows; r++) {
            idx = start + r - 1
            if (idx <= n) text = L[idx]
            else if (idx == n + 1 && cur != "") text = cur
            else text = ""
            if (length(text) > mw) text = substr(text, 1, mw)
            printf "\033[%d;%dH\033[0m%s", top + r - 1, mx, text
            for (p = length(text); p < mw; p++) printf " "
        }
        printf "\033[0m"
    }
    BEGIN {
        if (tui) {
            n = 0
            while ((getline line < state) > 0) {
                if (n >= rows) {
                    for (j = 1; j < rows; j++) L[j] = L[j + 1]
                    n = rows - 1
                }
                L[++n] = line
            }
            close(state)
            cur = prefix
            word = ""
            draw()
            fflush()
        }
    }
    {
        type = field($0, "type")
        if (type == "delta") {
            text = decode(field($0, "text"))
            if (tui) {
                feed(text)
                draw()
                fflush()
            } else {
                printf "%s", text
                fflush()
            }
        } else if (type == "complete") {
            content = field($0, "content")
            printf "%s", content > out
            close(out)
            done = 1
        } else if (type == "error") {
            message = decode(field($0, "message"))
            failed = 1
            if (!tui) {
                printf "\noc: stream error: %s\n", message > "/dev/stderr"
            }
        }
    }
    END {
        if (tui) {
            flush_word()
            if (cur != "") { add_line(cur); cur = "" }
            draw()
            fflush()
            printf "" > state
            for (r = 1; r <= n; r++) print L[r] > state
            close(state)
        }
        if (!done || failed) exit 1
    }'
}

# --- Trusted coding-agent tools --------------------------------------------

agent_json_get() {
    jsonfile=$1
    jsonkey=$2
    busybox awk -v file="$jsonfile" -v key="$jsonkey" '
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
    function decode(s,   i, n, c, o, cp) {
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
    function find_value(s, key,   needle, from, n, p, i, c, esc, raw) {
        needle = "\"" key "\""
        n = length(s)
        from = 1
        while (from <= n) {
            p = index(substr(s, from), needle)
            if (p == 0) return ""
            p = p + from - 1
            i = p + length(needle)
            while (i <= n) {
                c = substr(s, i, 1)
                if (c == " " || c == "\t" || c == "\n" || c == "\r") i++
                else break
            }
            if (substr(s, i, 1) != ":") {
                from = p + 1
                continue
            }
            i++
            while (i <= n) {
                c = substr(s, i, 1)
                if (c == " " || c == "\t" || c == "\n" || c == "\r") i++
                else break
            }
            if (substr(s, i, 1) != "\"") return ""
            i++
            raw = ""
            esc = 0
            for (; i <= n; i++) {
                c = substr(s, i, 1)
                if (esc) {
                    raw = raw "\\" c
                    esc = 0
                } else if (c == "\\") {
                    esc = 1
                } else if (c == "\"") {
                    break
                } else {
                    raw = raw c
                }
            }
            if (i > n) return ""
            return decode(raw)
        }
        return ""
    }
    BEGIN {
        s = ""
        while ((getline line < file) > 0) s = s line "\n"
        close(file)
        printf "%s", find_value(s, key)
    }'
}

agent_extract_tools() {
    textfile=$1
    outdir=$2
    rm -f "$outdir"/tool.*.json 2>/dev/null || true
    busybox awk -v file="$textfile" -v dir="$outdir" '
    function read_all(f,   s, line) {
        s = ""
        while ((getline line < f) > 0) s = s line "\n"
        close(f)
        return s
    }
    function attr(tag, key,   p, rest, q) {
        p = index(tag, key "=\"")
        if (p == 0) return ""
        rest = substr(tag, p + length(key) + 2)
        q = index(rest, "\"")
        if (q == 0) return ""
        return substr(rest, 1, q - 1)
    }
    function esc(s,   i, n, c, o) {
        n = length(s)
        o = ""
        for (i = 1; i <= n; i++) {
            c = substr(s, i, 1)
            if (c == "\\") o = o "\\\\"
            else if (c == "\"") o = o "\\\""
            else if (c == "\n") o = o "\\n"
            else if (c == "\r") o = o "\\r"
            else if (c == "\t") o = o "\\t"
            else o = o c
        }
        return o
    }
    function has_dsml_invoke(s,   i, n, q, r, tag) {
        n = length(s)
        i = 1
        while (i <= n) {
            q = index(substr(s, i), "<")
            if (q == 0) return 0
            q = i + q - 1
            r = index(substr(s, q), ">")
            if (r == 0) return 0
            r = q + r - 1
            tag = substr(s, q, r - q + 1)
            if (substr(tag, 1, 2) != "</" && index(tag, "DSML") > 0 && tag ~ /invoke/) return 1
            i = r + 1
        }
        return 0
    }
    function flush_invoke(   f) {
        if (cur_tool == "") return
        count++
        f = dir "/tool." count ".json"
        printf "{\"tool\":\"%s\"", esc(cur_tool) > f
        if (seen_path) printf ",\"path\":\"%s\"", esc(val_path) > f
        if (seen_content) printf ",\"content\":\"%s\"", esc(val_content) > f
        if (seen_command) printf ",\"command\":\"%s\"", esc(val_command) > f
        printf "}" > f
        close(f)
        cur_tool = ""
        seen_path = 0
        seen_content = 0
        seen_command = 0
    }
    function parse_dsml(s,   i, n, q, r, tag, field, val_start, j, cq, cr, ctag, content, closed) {
        n = length(s)
        i = 1
        cur_tool = ""
        while (i <= n) {
            q = index(substr(s, i), "<")
            if (q == 0) break
            q = i + q - 1
            r = index(substr(s, q), ">")
            if (r == 0) break
            r = q + r - 1
            tag = substr(s, q, r - q + 1)
            i = r + 1
            if (index(tag, "DSML") == 0) continue
            if (substr(tag, 1, 2) == "</") {
                if (tag ~ /invoke/) flush_invoke()
                continue
            }
            if (tag ~ /invoke/) {
                cur_tool = attr(tag, "name")
                seen_path = 0
                seen_content = 0
                seen_command = 0
                continue
            }
            if (tag ~ /parameter/) {
                field = attr(tag, "name")
                if (field == "" || cur_tool == "") continue
                val_start = i
                j = i
                closed = 0
                while (j <= n) {
                    cq = index(substr(s, j), "<")
                    if (cq == 0) break
                    cq = j + cq - 1
                    if (substr(s, cq, 2) == "</") {
                        cr = index(substr(s, cq), ">")
                        if (cr == 0) break
                        cr = cq + cr - 1
                        ctag = substr(s, cq, cr - cq + 1)
                        if (index(ctag, "DSML") > 0 && ctag ~ /parameter/) {
                            closed = 1
                            content = substr(s, val_start, cq - val_start)
                            i = cr + 1
                            break
                        }
                    }
                    j = cq + 1
                }
                if (!closed) break
                if (field == "path") { val_path = content; seen_path = 1 }
                else if (field == "content") { val_content = content; seen_content = 1 }
                else if (field == "command") { val_command = content; seen_command = 1 }
            }
        }
        flush_invoke()
    }
    function parse_json(s,   i, n, c, start, depth, instr, escflag, j, obj, f) {
        n = length(s)
        i = 1
        while (i <= n) {
            c = substr(s, i, 1)
            if (c != "{") { i++; continue }
            start = i
            depth = 0
            instr = 0
            escflag = 0
            j = i
            while (j <= n) {
                c = substr(s, j, 1)
                if (instr) {
                    if (escflag) escflag = 0
                    else if (c == "\\") escflag = 1
                    else if (c == "\"") instr = 0
                } else {
                    if (c == "\"") instr = 1
                    else if (c == "{") depth++
                    else if (c == "}") {
                        depth--
                        if (depth == 0) break
                    }
                }
                j++
            }
            if (j > n || depth != 0) break
            obj = substr(s, start, j - start + 1)
            if (obj ~ /"tool"[ \t\r\n]*:[ \t\r\n]*"/) {
                count++
                f = dir "/tool." count ".json"
                printf "%s", obj > f
                close(f)
            }
            i = j + 1
        }
    }
    BEGIN {
        s = read_all(file)
        count = 0
        if (has_dsml_invoke(s)) parse_dsml(s)
        else parse_json(s)
        print count
    }'
}

agent_show_file() {
    prefix=$1
    file=$2
    if [ "$TUI_MODE" = tui ]; then
        tui_add_main_file "$prefix" "$file"
    else
        if [ -s "$file" ]; then
            printf '%s ' "$prefix"
            cat "$file"
            printf '\n'
        fi
    fi
}

agent_cap_file() {
    busybox head -n 120 "$1" 2>/dev/null | busybox cut -c 1-4000 > "$2"
}

agent_append_result_history() {
    esc_result=$(json_escape_file "$TOOL_RESULT")
    printf '{"role":"user","content":"%s"}\n' "$esc_result" >> "$HIST"
}

agent_run_tool() {
    case "$TOOL_NAME" in
        write_file)
            path=$(agent_json_get "$TOOL_JSON" path)
            if [ -z "$path" ]; then
                printf 'write_file: missing path\n' > "$TOOL_RESULT"
                agent_show_file "error>" "$TOOL_RESULT"
                return 1
            fi
            case "$path" in
                /*) target=$path ;;
                *) target="$WORKDIR/$path" ;;
            esac
            pdir=$(busybox dirname "$target" 2>/dev/null)
            mkdir -p "$pdir" > "$TOOL_OUT" 2>&1
            rc=$?
            if [ "$rc" -eq 0 ]; then
                agent_json_get "$TOOL_JSON" content > "$target" 2>>"$TOOL_OUT"
                rc=$?
            fi
            bytes=0
            if [ -f "$target" ]; then
                bytes=$(wc -c < "$target" 2>/dev/null)
                bytes=$(printf '%s' "$bytes" | tr -d ' ')
            fi
            printf 'write_file %s (%s bytes)' "$path" "$bytes" > "$TEXT"
            agent_show_file "tool>" "$TEXT"
            if [ "$rc" -eq 0 ]; then
                printf 'Tool result: wrote %s (%s bytes)\n' "$path" "$bytes" > "$TOOL_RESULT"
            else
                printf 'Tool result: write_file failed (rc=%s)\n' "$rc" > "$TOOL_RESULT"
            fi
            if [ -s "$TOOL_OUT" ]; then cat "$TOOL_OUT" >> "$TOOL_RESULT"; fi
            ;;
        read_file)
            path=$(agent_json_get "$TOOL_JSON" path)
            if [ -z "$path" ]; then
                printf 'read_file: missing path\n' > "$TOOL_RESULT"
                agent_show_file "error>" "$TOOL_RESULT"
                return 1
            fi
            case "$path" in
                /*) target=$path ;;
                *) target="$WORKDIR/$path" ;;
            esac
            busybox cat "$target" > "$TOOL_OUT" 2>&1
            rc=$?
            agent_cap_file "$TOOL_OUT" "$TOOL_RES"
            printf 'read_file %s' "$path" > "$TEXT"
            agent_show_file "tool>" "$TEXT"
            printf 'Tool result: read_file %s (exit %s)\n' "$path" "$rc" > "$TOOL_RESULT"
            if [ -s "$TOOL_RES" ]; then cat "$TOOL_RES" >> "$TOOL_RESULT"; else printf '(no output)\n' >> "$TOOL_RESULT"; fi
            if [ -s "$TOOL_RES" ]; then agent_show_file "out>" "$TOOL_RES"; fi
            ;;
        list_dir)
            path=$(agent_json_get "$TOOL_JSON" path)
            [ -z "$path" ] && path="."
            case "$path" in
                /*) target=$path ;;
                *) target="$WORKDIR/$path" ;;
            esac
            busybox ls -la "$target" > "$TOOL_OUT" 2>&1
            rc=$?
            agent_cap_file "$TOOL_OUT" "$TOOL_RES"
            printf 'list_dir %s' "$path" > "$TEXT"
            agent_show_file "tool>" "$TEXT"
            printf 'Tool result: list_dir %s (exit %s)\n' "$path" "$rc" > "$TOOL_RESULT"
            if [ -s "$TOOL_RES" ]; then cat "$TOOL_RES" >> "$TOOL_RESULT"; else printf '(no output)\n' >> "$TOOL_RESULT"; fi
            if [ -s "$TOOL_RES" ]; then agent_show_file "out>" "$TOOL_RES"; fi
            ;;
        shell)
            cmd=$(agent_json_get "$TOOL_JSON" command)
            printf 'shell: %s' "$cmd" > "$TEXT"
            agent_show_file "tool>" "$TEXT"
            (cd "$WORKDIR" && busybox timeout "$TOOL_TIMEOUT" sh -c "$cmd") > "$TOOL_OUT" 2>&1
            rc=$?
            agent_cap_file "$TOOL_OUT" "$TOOL_RES"
            printf 'Tool result: shell exit=%s\n' "$rc" > "$TOOL_RESULT"
            if [ -s "$TOOL_RES" ]; then cat "$TOOL_RES" >> "$TOOL_RESULT"; else printf '(no output)\n' >> "$TOOL_RESULT"; fi
            if [ -s "$TOOL_RES" ]; then agent_show_file "out>" "$TOOL_RES"; fi
            ;;
        *)
            printf 'Unknown tool: %s\n' "$TOOL_NAME" > "$TOOL_RESULT"
            agent_show_file "error>" "$TOOL_RESULT"
            return 1
            ;;
    esac
    return 0
}

fetch_agent_response() {
    wget -q -T "$TIMEOUT" -O "$RESP" \
        --header='Content-Type: application/json' \
        --header="x-opencode-session: $SESSION" \
        --post-file="$REQ" \
        "$RELAY_URL"
    rc=$?
    [ "$rc" -eq 0 ] || return 1
    raw_assistant=$(extract_content "$RESP") || return 1
    return 0
}

cleanup() {
    tui_exit
    rm -f "$HIST" "$REQ" "$RESP" "$RAW" "$MAIN_STATE" "$TEXT" \
          "$TOOL_OUT" "$TOOL_RES" "$TOOL_RESULT"
    rm -rf "$TOOLS_DIR"
}
trap cleanup EXIT HUP INT TERM

if tui_init; then
    tui_enter
    tui_draw_frame
    : > "$MAIN_STATE"
    tui_clear_main
    tui_draw_sidebar
    tui_draw_footer
else
    TUI_MODE=plain
    printf 'oc chat — model=%s session=%s transport=%s\n' "$MODEL" "$SESSION" "$TRANSPORT"
    printf 'Commands: /shell (shell in %s; exit returns), /clear (reset history), /quit (or Ctrl-D) to exit.\n' "$WORKDIR"
fi

while :; do
    if [ "$TUI_MODE" = tui ]; then
        tui_draw_sidebar
        tui_draw_footer
        tui_draw_prompt
    else
        printf 'you> '
    fi

    if ! IFS= read -r line; then
        if [ "$TUI_MODE" = plain ]; then printf '\n'; fi
        break
    fi

    if [ "$TUI_MODE" = tui ]; then
        tui_move "$DOCK_ROW" 1
        printf '\033[2K'
        tui_move "$FOOTER_ROW" 1
        printf '\033[2K'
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
            TURNS=0
            STATUS=idle
            if [ "$TUI_MODE" = tui ]; then
                : > "$MAIN_STATE"
                tui_clear_main
            else
                printf 'history cleared\n'
            fi
            continue
            ;;
        /shell)
            if [ "$TUI_MODE" = tui ]; then
                tui_exit
                printf '\n'
            fi
            printf '[oc.sh] shell in %s (type exit to return)\n' "$WORKDIR"
            (cd "$WORKDIR" && PS1="oc-shell[$WORKDIR] # " sh -i)
            rc=$?
            if [ "$TUI_MODE" = tui ]; then
                tui_enter
                tui_draw_frame
                STATUS=idle
                FOOTER_MSG=
                printf 'returned to oc.sh (shell exit %s)' "$rc" > "$TEXT"
                tui_add_main_file "shell>" "$TEXT"
            else
                printf '[oc.sh] returned from shell (exit %s)\n' "$rc"
            fi
            continue
            ;;
        /help)
            if [ "$AGENT" = 1 ]; then
                help_text="Agent mode (workspace $WORKDIR): tools shell, write_file, read_file, list_dir. /shell opens a shell in $WORKDIR (exit returns), /clear resets history, /quit exits."
            else
                help_text="Type a message and press Enter. /shell opens a shell in $WORKDIR (exit returns), /clear resets history, /quit exits."
            fi
            if [ "$TUI_MODE" = tui ]; then
                printf '%s' "$help_text" > "$TEXT"
                tui_add_main_file "help" "$TEXT"
            else
                printf '%s\n' "$help_text"
            fi
            continue
            ;;
    esac

    raw_user=$(json_escape "$line")
    printf '{"role":"user","content":"%s"}\n' "$raw_user" >> "$HIST"

    if [ "$TUI_MODE" = tui ]; then
        STATUS=waiting
        FOOTER_MSG=
        tui_draw_sidebar
        tui_draw_footer
        printf '%s' "$line" > "$TEXT"
        tui_add_main_file "you>" "$TEXT"
    else
        printf 'waiting...\n'
    fi

    if [ "$AGENT" = 1 ]; then
        AGENT_STEP=0
        while :; do
            AGENT_STEP=$((AGENT_STEP + 1))
            if [ "$AGENT_STEP" -gt "$MAX_TOOL_STEPS" ]; then
                STATUS=error
                printf 'agent tool step limit reached (%s)' "$MAX_TOOL_STEPS" > "$TEXT"
                agent_show_file "error>" "$TEXT"
                break
            fi

            build_request
            STATUS=waiting
            if [ "$TUI_MODE" = tui ]; then
                FOOTER_MSG="waiting for model (step $AGENT_STEP)"
                tui_draw_sidebar
                tui_draw_footer
            fi

            if ! fetch_agent_response; then
                STATUS=error
                printf 'request failed (step %s)' "$AGENT_STEP" > "$TEXT"
                agent_show_file "error>" "$TEXT"
                break
            fi

            printf '%s' "$raw_assistant" > "$RAW"
            json_unescape "$RAW" > "$TEXT"
            TOOL_COUNT=$(agent_extract_tools "$TEXT" "$TOOLS_DIR")

            if [ "${TOOL_COUNT:-0}" -eq 0 ]; then
                if [ "$TUI_MODE" = tui ]; then
                    tui_add_main_file "oc>" "$TEXT"
                else
                    printf 'oc> '
                    cat "$TEXT"
                    printf '\n'
                fi
                printf '{"role":"assistant","content":"%s"}\n' "$raw_assistant" >> "$HIST"
                break
            fi

            printf '{"role":"assistant","content":"%s"}\n' "$raw_assistant" >> "$HIST"
            AGENT_FINAL=0
            tool_idx=1
            while [ "$tool_idx" -le "$TOOL_COUNT" ]; do
                TOOL_JSON="$TOOLS_DIR/tool.$tool_idx.json"
                TOOL_NAME=$(agent_json_get "$TOOL_JSON" tool)
                case "$TOOL_NAME" in
                    write_file|read_file|list_dir|shell)
                        STATUS="tool:$TOOL_NAME"
                        if [ "$TUI_MODE" = tui ]; then
                            FOOTER_MSG="tool: $TOOL_NAME"
                            tui_draw_sidebar
                            tui_draw_footer
                        fi
                        agent_run_tool
                        agent_append_result_history
                        FOOTER_MSG=
                        ;;
                    final)
                        final_text=$(agent_json_get "$TOOL_JSON" content)
                        printf '%s' "$final_text" > "$TEXT"
                        if [ "$TUI_MODE" = tui ]; then
                            tui_add_main_file "oc>" "$TEXT"
                        else
                            printf 'oc> '
                            cat "$TEXT"
                            printf '\n'
                        fi
                        AGENT_FINAL=1
                        break
                        ;;
                    *)
                        printf 'Unknown tool: %s\n' "$TOOL_NAME" > "$TOOL_RESULT"
                        agent_show_file "error>" "$TOOL_RESULT"
                        agent_append_result_history
                        ;;
                esac
                tool_idx=$((tool_idx + 1))
            done
            if [ "$AGENT_FINAL" = 1 ]; then
                break
            fi
            continue
        done
        TURNS=$((TURNS + 1))
        STATUS=idle
        FOOTER_MSG=
        continue
    fi

    build_request
    case "$TRANSPORT" in
        stream|sse|wss)
            : > "$RAW"
            if [ "$TUI_MODE" = tui ]; then
                STATUS=streaming
                tui_draw_sidebar
                tui_draw_footer
                stream_response
                rc=$?
                if [ "$rc" -ne 0 ]; then
                    STATUS=error
                    printf 'stream request failed (exit %s)' "$rc" > "$TEXT"
                    tui_add_main_file "error" "$TEXT"
                    continue
                fi
            else
                printf 'oc> '
                stream_response
                rc=$?
                printf '\n'
                if [ "$rc" -ne 0 ]; then
                    printf 'stream request failed (wget/stream exit %s)\n' "$rc" >&2
                    continue
                fi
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
                if [ "$TUI_MODE" = tui ]; then
                    STATUS=error
                    printf 'request failed (wget exit %s)' "$rc" > "$TEXT"
                    tui_add_main_file "error" "$TEXT"
                else
                    printf 'request failed (wget exit %s)\n' "$rc" >&2
                    if [ -s "$RESP" ]; then
                        printf 'response: '
                        cat "$RESP" >&2
                        printf '\n' >&2
                    fi
                fi
                continue
            fi

            if ! raw_assistant=$(extract_content "$RESP"); then
                if [ "$TUI_MODE" = tui ]; then
                    STATUS=error
                    printf 'could not parse response' > "$TEXT"
                    tui_add_main_file "error" "$TEXT"
                else
                    printf 'could not parse response:\n' >&2
                    cat "$RESP" >&2
                    printf '\n' >&2
                fi
                continue
            fi

            if [ "$TUI_MODE" = tui ]; then
                printf '%s' "$raw_assistant" > "$RAW"
                json_unescape "$RAW" > "$TEXT"
                tui_add_main_file "oc>" "$TEXT"
            else
                printf 'oc> '
                printf '%s' "$raw_assistant" > "$RAW"
                json_unescape "$RAW"
                printf '\n'
            fi
            ;;
    esac

    printf '{"role":"assistant","content":"%s"}\n' "$raw_assistant" >> "$HIST"
    TURNS=$((TURNS + 1))
    STATUS=idle
done
