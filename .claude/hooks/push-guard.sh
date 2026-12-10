#!/bin/sh
# Before a Bash or PowerShell call: refuse what only the owner does. That is a git push whose
# destination is main or a tag, a force push, any git tag, any gh release, gh pr merge with --auto
# or --admin, and a mutating gh api call on releases or git refs. Exit 2 blocks the call and shows
# the one-line reason; everything else exits 0.
# settings.json's deny rules match spellings, so a new spelling gets through. This reads what the
# command does, and refuses when it cannot tell. It runs under Git Bash on Windows and sh on Linux,
# before every call, so a command without a trigger word exits before any other process starts.
# Past that: sed for JSON escapes, tr for capitals, an awk for git and home variables in the
# command and in each ! alias, git to resolve a push or an alias, and a subshell for the hook's body and for each shell, eval, alias and
# heredoc whose text it checks.
LC_ALL=C
export LC_ALL
set -f
nl='
'

# One line: a pretty-printed input's newlines are only between JSON tokens.
input=
while IFS= read -r line || [ -n "$line" ]; do input="$input $line"; done

refuse() {
  printf 'push-guard: %s. This is the owner'"'"'s step: hand over the command.\n' "$1" >&2
  exit 2
}
# mentions TEXT: TEXT names a push, a tag, a release, a merge or the API.
mentions() {
  case $1 in
    *[Pp][Uu][Ss][Hh]* | *[Tt][Aa][Gg]* | *[Rr][Ee][Ll][Ee][Aa][Ss][Ee]* | *[Mm][Ee][Rr][Gg][Ee]* | *[Aa][Pp][Ii]*) return 0 ;;
  esac
  return 1
}
# lower WORD: sets lc to WORD in lower case; tr runs only when there is a capital.
lower() {
  case $1 in
    *[A-Z]*) lc=$(printf '%s' "$1" | tr 'A-Z' 'a-z') ;;
    *) lc=$1 ;;
  esac
}
# env_awk: reads a command on stdin; exits 3 with the reason on stdout when it names a GIT_
# variable outside the few that can neither redirect git nor run a command (GIT_TRACE,
# GIT_TERMINAL_PROMPT, ...), even to read it, or when it runs git or gh and names a variable that
# moves git's global configuration (HOME, HOMEDRIVE, HOMEPATH, USERPROFILE, XDG_CONFIG_HOME, in any
# case as on Windows) other than to read it. Reads: $HOME, ${HOME...}, $env:HOME and ${env:HOME}
# when no assignment or foreach binds them, cmd's %HOME%, and a name in a path (/home, home/) or
# joined into a longer word (env:HOME, feat/home-screen) that no assignment follows. A writing
# cmdlet beside an environment drive (Set-Item env:HOME), a home name stuck to an option
# (printf -vHOME), and a cleared or replaced environment (env -i, sudo -H, su, doas) are refused too. The command is
# read several ways: as written and with its line joins removed; each brace group beside a name
# (G{,}IT_DIR) expanded; PowerShell's backticks dropped before or after the expansions; an
# expansion's argument, and a command substitution, kept or dropped; and a backslash dropped or
# read as a slash. An expansion counts as empty, and quotes, backticks, braces and cmd's ^ go, so
# a name in pieces (GI${x}T_DIR, G$( (:) )IT_DIR, $1HOME, H""OME, G\IT_DIR) is whole. Beside git,
# $'\x..' escapes, {a..b} sequences next to a word and a case inside $( ) are refused rather than
# decoded. A name made
# from a variable's value or a command's output is beyond the hook.
env_awk='
function bad(m) { print m; exit 3 }
function isw(c) { return c != "" && index("abcdefghijklmnopqrstuvwxyz0123456789_", c) > 0 }
function isj(c) { return c != "" && index("-./:~", c) > 0 }
# mask(s): s with each character inside quotes or after a backslash turned into x, so that only
# the characters the shell reads as syntax are left.
function mask(s,   r, n, k, c, q) {
  r = ""; q = ""; n = length(s)
  for (k = 1; k <= n; k++) {
    c = substr(s, k, 1)
    if (q == "" && c == "\\" && k < n) { r = r c "x"; k++; continue }
    if (q == "\"" && c == "\\" && k < n) { r = r "xx"; k++; continue }
    if (q != "" && c == q) q = ""
    else if (q == "" && (c == "\"" || c == "'"'"'")) q = c
    else if (q != "") c = "x"
    r = r c
  }
  return r
}
# braces(s): adds s to bx with each {a,b} group expanded that holds no unquoted blank and touches
# a letter, digit, _, quote, } ) $ or backtick (bash never brace-expands ${...}); false past 16.
function braces(s,   ms, off, r, b, e, k, c, a, n, from) {
  ms = mask(s)
  off = 0
  for (;;) {
    r = substr(ms, off + 1)
    if (!match(r, /[A-Za-z0-9_"'"'"'})$`]\{[^{} \t\n]*,[^{} \t\n]*\}|\{[^{} \t\n]*,[^{} \t\n]*\}[A-Za-z0-9_"'"'"'$`]/)) {
      if (nb >= 16) return 0
      bx[++nb] = s
      return 1
    }
    b = off + (substr(r, RSTART, 1) == "{" ? RSTART : RSTART + 1)
    if (b == 1 || substr(ms, b - 1, 1) != "$") break
    off = b
  }
  e = b + index(substr(ms, b + 1), "}")
  n = 0; from = b + 1
  for (k = b + 1; k <= e; k++) {
    c = substr(ms, k, 1)
    if (c == "," || k == e) { a[++n] = substr(s, from, k - from); from = k + 1 }
  }
  for (k = 1; k <= n; k++)
    if (!braces(substr(s, 1, b - 1) a[k] substr(s, e + 1))) return 0
  return 1
}
# psassign(s): s, the text after $env:NAME, assigns it (=, op=, ??=, or a comma: PowerShell sets
# several at once), past blanks and <# #> comments.
function psassign(s,   i, e) {
  while ((i = index(s, "<#")) > 0) {
    e = index(substr(s, i), "#>")
    if (!e) return 1
    s = substr(s, 1, i - 1) " " substr(s, i + e + 1)
  }
  sub(/^[ \t]+/, "", s)
  # A comma lists values (Write-Output $env:A, $env:B) unless an = follows in the statement, which
  # a trailing comma carries on to the next line.
  if (substr(s, 1, 1) == ",") {
    gsub(/,[ \t]*\n/, ",", s)
    sub(/[;|\n].*/, "", s)
    return index(s, "=") > 0
  }
  return s ~ /^(=|[-+*\/%]=|\?\?=)/
}
# dropsubs(s): s without its command substitutions $( ), nested ones too, skipping quoted text
# inside; a $( that never closes stays.
function dropsubs(s,   r, i, k, n, d, c, q) {
  r = ""
  while ((i = index(s, "$(")) > 0) {
    n = length(s); d = 0
    for (k = i + 1; k <= n; k++) {
      c = substr(s, k, 1)
      if (c == "\\") k++
      else if (c == "\"" || c == "'"'"'") {
        q = index(substr(s, k + 1), c)
        if (!q) { k = n + 1; break }
        k += q
      } else if (c == "(") d++
      else if (c == ")" && --d == 0) break
    }
    if (k > n) { r = r substr(s, 1, i + 1); s = substr(s, i + 2); continue }
    r = r substr(s, 1, i - 1)
    s = substr(s, k + 1)
  }
  return r s
}
# norm(s, early, drop, bs, keep): s with expansions, quotes and escapes taken out. keep leaves the
# name of each expansion, for the GIT_ check, which refuses a read too.
function norm(s, early, drop, bs, keep,   r, m, pre, nm) {
  if (early) gsub(/`/, "", s)
  gsub(/\^/, "", s)
  r = ""
  while (match(s, /\$\{?[Ee][Nn][Vv]:[A-Za-z0-9_`]*\}?/)) {
    m = substr(s, RSTART, RLENGTH)
    pre = substr(s, 1, RSTART - 1)
    s = substr(s, RSTART + RLENGTH)
    nm = m
    sub(/^\$\{?[Ee][Nn][Vv]:/, "", nm)
    sub(/\}$/, "", nm)
    if (keep || psassign(s) || tolower(pre) ~ /foreach[ \t]*\([ \t]*$/) r = r pre " " nm " ="
    else r = r pre " "
  }
  s = r s
  # ${NAME=...} and ${NAME:=...} set NAME.
  r = ""
  while (match(s, /\$\{[A-Za-z_][A-Za-z0-9_]*:?=/)) {
    m = substr(s, RSTART + 2, RLENGTH - 2)
    sub(/:?=$/, "", m)
    r = r substr(s, 1, RSTART - 1) " " m " ="
    s = substr(s, RSTART + RLENGTH)
  }
  s = r s
  if (keep) gsub(/\$/, " ", s)
  else {
    if (drop) {
      gsub(/\$\{[^}]*\}?/, "", s)
      s = dropsubs(s)
      gsub(/`[^`]*`/, "", s)
    }
    gsub(/\$\{[#!]?[A-Za-z0-9_]*[-:#%\/^,@+?0-9 ]*/, "", s)
    gsub(/\$[A-Za-z_][A-Za-z0-9_]*/, "", s)
    gsub(/\$[0-9@*#?!$-]/, "", s)
    gsub(/%[^% \t\n;=&|]*%/, "", s)
  }
  gsub(/\\/, bs ? "/" : "", s)
  gsub(/[$"'"'"'`{}]/, "", s)
  return s
}
# joined(t, i, j): the name from i to before j is in a path (/home, home/) or part of a longer word,
# joined by - . / : or ~ to letters or digits (env:/HOME too), and no assignment (=, op=, ++, --,
# a comma) follows that word.
function joined(t, i, j,   k, c, d, run) {
  k = i - 1
  while (k > 1 && isj(substr(t, k, 1))) k--
  run = substr(t, k + 1, i - 1 - k)
  if (!((run != "" && (isw(substr(t, k, 1)) || index(run, "/"))) || substr(t, j, 1) == "/" ||
        (isj(substr(t, j, 1)) && isw(substr(t, j + 1, 1)))))
    return 0
  k = j
  for (;;) {
    while (isw(substr(t, k, 1))) k++
    if (isj(substr(t, k, 1)) && isw(substr(t, k + 1, 1))) { k++; continue }
    break
  }
  while (k <= length(t) && index(" \t", substr(t, k, 1))) k++
  c = substr(t, k, 1); d = substr(t, k + 1, 1)
  if (c == "=" || c == ",") return 0
  if (index("+-*/%&^|", c) && d == "=") return 0
  if ((c == "+" || c == "-") && d == c && !isw(substr(t, k + 2, 1))) return 0
  if ((c == "<" || c == ">") && d == c && substr(t, k + 2, 1) == "=") return 0
  return 1
}
# gitvars(t): refuses a GIT_ name outside the list; one beside a dot or a slash is part of a file
# name (.git_archival.txt, docs/git_notes.md), not a variable.
# Env:/NAME in PowerShell is the drive, though: it is kept, and so is X:/NAME when the command makes
# a drive. A name stuck to an option letter (env -SGIT_DIR=x) counts too.
function gitvars(t,   n, a, k, w, r) {
  gsub(/[Ee][Nn][Vv]:[.\/][Gg][Ii][Tt]_/, "env: GIT_", t)
  if ((" " tolower(t) " ") ~ /[^a-z0-9_-](new-psdrive|ndr|mount)[^a-z0-9_-]/)
    gsub(/:[.\/][Gg][Ii][Tt]_/, ": GIT_", t)
  gsub(/[.\/][Gg][Ii][Tt]_/, ".", t)
  gsub(/[Gg][Ii][Tt]_[A-Za-z0-9_]*[.\/]/, ".", t)
  n = split(t, a, /[^A-Za-z0-9_]+/)
  for (k = 1; k <= n; k++)
    if (tolower(a[k]) ~ /^git_/) gitname(a[k])
  r = " " t
  while (match(r, /[^A-Za-z0-9_-]-[A-Za-z]+[Gg][Ii][Tt]_[A-Za-z0-9_]*/)) {
    w = substr(r, RSTART + 1, RLENGTH - 1)
    r = substr(r, RSTART + RLENGTH)
    sub(/^-[A-Za-z]*[Gg][Ii][Tt]_/, "GIT_", w)
    gitname(w)
  }
}
function gitname(w) {
  if (tolower(w) !~ /^git_(trace[a-z0-9_]*|terminal_prompt|(author|committer)_(name|email|date)|optional_locks|merge_autoedit|flush|advice|curl_verbose|(literal|glob|noglob|icase)_pathspecs)$/)
    bad("the command names " w ", a variable that can change what git reads, which the hook cannot follow")
}
function homevars(t,   lt, r, off, p, q) {
  lt = " " tolower(t) " "
  hv = "[^a-z0-9_](home|homedrive|homepath|userprofile|xdg_config_home)[^a-z0-9_]"
  if (lt ~ /[^a-z0-9_-]-[a-z]+(home|homedrive|homepath|userprofile|xdg_config_home)[^a-z0-9_]/)
    bad("the command runs git or gh and names a home variable inside an option, which can move git'"'"'s global configuration")
  # env reads its own options and assignments up to the program; sudo options may take a value; su,
  # doas and runuser set the target user'"'"'s home whatever their options.
  if (lt ~ /[^a-z0-9_-]env([ \t]+(-[ucs][ \t]+[^ \t\n;|&]+|-[^ \t\n;|&]*|[a-z_][a-z0-9_]*=[^ \t\n;|&]*))*[ \t]+(-[a-z]*i[a-z]*|--i[a-z-]*|-)[ \t\n]/ ||
      (" " t " ") ~ /[^A-Za-z0-9_-]sudo([ \t]+(-[ugCDprtTUh][ \t]+[^ \t\n;|&]+|-[^ \t\n;|&]*))*[ \t]+-([A-Za-z]*[Hi][A-Za-z]*|-login|-set-home)[ \t\n]/ ||
      lt ~ /[^a-z0-9_-](su|doas|runuser)[ \t\n]/)
    bad("the command runs git or gh with a cleared or replaced environment, which can move git'"'"'s global configuration")
  if (lt ~ /[^a-z0-9_](env:|environment|new-psdrive|ndr|mount)/ && lt ~ hv &&
      lt ~ /[^a-z0-9_-](set-item|new-item|remove-item|clear-item|set-content|add-content|clear-content|copy-item|move-item|rename-item|set-variable|new-variable|si|ni|ri|rm|rd|rmdir|del|erase|cli|sc|ac|clc|cpi|copy|cp|mi|move|mv|rni|ren|set|sv|nv)[^a-z0-9_-]/)
    bad("the command runs git or gh and writes beside the environment drive and a home variable, which can move git'"'"'s global configuration")
  r = lt; off = 0
  while (match(r, hv)) {
    p = off + RSTART + 1
    q = off + RSTART + RLENGTH - 1
    if (!joined(lt, p, q))
      bad("the command runs git or gh and names " substr(t, p - 1, q - p) " other than to read it, which can move git'"'"'s global configuration")
    off = q - 1
    r = substr(lt, off + 1)
  }
}
{ s = NR == 1 ? $0 : s "\n" $0 }
END {
  v[1] = s
  nv = 1
  j = s
  gsub(/\\\n/, "", j)
  gsub(/`\n/, "", j)
  if (j != s) v[++nv] = j
  nb = 0
  for (i = 1; i <= nv; i++)
    if (!braces(v[i])) bad("the command has more brace alternatives than the hook reads")
  # Only the readings that can differ: backticks, ${ or $(, a backslash.
  ne = index(s, "`") ? 1 : 0
  nd = index(s, "${") || index(s, "$(") || ne ? 1 : 0
  nbs = index(s, "\\") ? 1 : 0
  m = 0
  for (i = 1; i <= nb; i++)
    for (e = 0; e <= ne; e++)
      for (b = 0; b <= nbs; b++) {
        gitvars(norm(bx[i], e, 0, b, 1))
        for (d = 0; d <= nd; d++) t[++m] = norm(bx[i], e, d, b, 0)
      }
  rungit = (" " tolower(s) " ") ~ /[^a-z0-9_](git|gh)[^a-z0-9_]/
  for (k = 1; k <= m; k++) {
    gitvars(t[k])
    if ((" " tolower(t[k]) " ") ~ /[^a-z0-9_](git|gh)[^a-z0-9_]/) rungit = 1
  }
  if (!rungit) exit 0
  # Spellings the readings above do not decode: refused beside git rather than read.
  for (i = 1; i <= nv; i++) {
    if (v[i] ~ /\$'"'"'([^'"'"'\\]|\\.)*\\([xuUc]|[1-7]|0[0-7])/)
      bad("the command spells text with $'"'"'\\x'"'"' escapes beside git, which the hook does not read")
    if (v[i] ~ /[A-Za-z0-9_"'"'"'})$`]\{[^{} \t\n]*\.\.[^{} \t\n]*\}|\{[^{} \t\n]*\.\.[^{} \t\n]*\}[A-Za-z0-9_"'"'"'$`]/)
      bad("the command builds a word from a {a..b} sequence beside git, which the hook does not read")
    if (v[i] ~ /\$\(([^)]*[ \t\n;(|&])?case[ \t\n]/)
      bad("the command runs case inside $( ) beside git, which the hook does not read")
  }
  for (k = 1; k <= m; k++) homevars(t[k])
}'
# prog WORD: sets w to the program WORD names, without its directory or .exe, in lower case.
prog() {
  p=${1##*/}
  lower "${p##*\\}"
  w=${lc%.exe}
}

# json_read: t starts just after a string's opening quote. Takes the string off t and sets val to
# it, still escaped. It ends at the first quote that an odd run of backslashes does not escape.
json_read() {
  val=
  while :; do
    case $t in *'"'*) ;; *) return 1 ;; esac
    head=${t%%\"*}
    t=${t#*\"}
    h=$head
    while :; do case $h in *'\\') h=${h%??} ;; *) break ;; esac; done
    case $h in
      *'\') val=$val$head'"' ;;
      *) val=$val$head; return 0 ;;
    esac
  done
}
# json_skip: takes one value of any kind off the front of t.
json_skip() {
  jd=0
  while :; do
    jp=${t%%[\"\{\}\[\],]*}
    t=${t#"$jp"}
    case $t in
      '"'*) t=${t#\"}; json_read || return 1 ;;
      [\{\[]*) t=${t#?} jd=$((jd + 1)); continue ;;
      [\}\]]*) [ "$jd" -gt 0 ] || return 0; t=${t#?} jd=$((jd - 1)) ;;
      ,*) [ "$jd" -gt 0 ] || return 0; t=${t#,}; continue ;;
      *) return 1 ;;
    esac
    [ "$jd" -gt 0 ] || return 0
  done
}
# json_object FUNC: t is just inside an object. Takes the rest of it off t, calling FUNC KEY with t
# at each value; FUNC takes the value off. A \u escape in a key can spell any name: such a key fails.
json_object() {
  while :; do
    t=${t#"${t%%[![:space:]]*}"}
    case $t in '"'*) t=${t#\"} ;; *) return 1 ;; esac
    json_read || return 1
    case $val in *'\u'*) return 1 ;; esac
    t=${t#"${t%%[![:space:]]*}"}
    case $t in :*) t=${t#:} ;; *) return 1 ;; esac
    t=${t#"${t%%[![:space:]]*}"}
    "$1" "$val" || return 1
    t=${t#"${t%%[![:space:]]*}"}
    case $t in
      ,*) t=${t#,} ;;
      '}'*) t=${t#?}; return 0 ;;
      *) return 1 ;;
    esac
  done
}
# json_top KEY, json_tool KEY: FUNCs for the input's own keys and for those of its tool_input. A
# key that repeats replaces the earlier one, as in a JSON parser.
json_top() {
  case $1 in
    tool_input)
      jread= jcmd=
      case $t in '{'*) t=${t#\{}; json_object json_tool ;; *) json_skip ;; esac ;;
    cwd) json_text && jcwd=$val ;;
    tool_name) json_text && jtool=$val ;;
    *) json_skip ;;
  esac
}
json_tool() {
  case $1 in
    command)
      jread= jcmd=
      case $t in '"'*) t=${t#\"}; json_read && jread=1 jcmd=$val ;; *) json_skip ;; esac ;;
    *) json_skip ;;
  esac
}
# json_text: takes one value off t; sets val to it if it is a string, and to nothing if not.
json_text() {
  case $t in '"'*) t=${t#\"}; json_read ;; *) val=; json_skip ;; esac
}
# json_load: one pass over the input, as each read of a long command costs seconds. Sets jcmd, jcwd
# and jtool to their still-escaped strings; fails unless the input is read and has a command.
json_load() {
  jread= jcmd= jcwd= jtool=
  t=${input#"${input%%[![:space:]]*}"}
  case $t in '{'*) t=${t#\{} ;; *) return 1 ;; esac
  json_object json_top && [ -n "$jread" ]
}
# unescape: JSON escapes decoded, a line at a time. An escaped backslash is set aside first, so it
# cannot start another escape. A backtick before a newline joins the lines (PowerShell's line
# continuation); other newlines stay, and check_cmd joins sh's. CRLF and a lone CR are newlines (PowerShell
# ends a line at a CR). A tab stays a tab: in quotes it is part of the word. Other control
# characters: spaces.
unescape() {
  sed -e 's/\\\\/'"$soh"'/g' -e 's/\\r\\n/\\n/g' -e 's/\\r/\\n/g' \
    -e 's/`\\n/ /g' -e 's/\\n/\'"$nl"'/g' \
    -e 's/\\t/	/g' -e 's/\\"/"/g' -e 's/\\\//\//g' -e 's/\\[bf]/ /g' \
    -e 's/\\u0026/\&/g' -e 's/\\u003[cC]/</g' -e 's/\\u003[eE]/>/g' -e "s/\\\\u0027/'/g" \
    -e 's/\\u[0-9a-fA-F]\{4\}/ /g' -e 's/'"$soh"'/\\/g'
}

# use_lang LANG: how the text is quoted: sh (\ escapes), ps (PowerShell, ` escapes) or cmd (none,
# and ' is no quote).
use_lang() {
  lang=$1
  case $1 in sh) esc='\' ;; ps) esc='`' ;; *) esc= ;; esac
}

# words TEXT: sets wl to the words of one simple command, each followed by $soh, with one level of
# quotes taken off. Outside quotes, blanks, newlines and commas (PowerShell's argument arrays) end
# a word.
words() {
  ws=$1 wl= wd= wq= wm=o
  while :; do
    case $wm in
      o) wp=${ws%%[\"\'\\\`\ \	,$nl]*} ;;
      s) wp=${ws%%\'*} ;;
      *) wp=${ws%%[\"\\\`]*} ;;
    esac
    wd=$wd$wp ws=${ws#"$wp"}
    [ -n "$ws" ] || break
    wc=${ws%"${ws#?}"} ws=${ws#?}
    case $wm$wc in
      s\' | d\") wm=o ;;
      o\') if [ "$lang" = cmd ]; then wd=$wd$wc; else wm=s wq=1; fi ;;
      o\") wm=d wq=1 ;;
      [od]\\ | [od]\`)
        if [ "$wc" = "$esc" ]; then
          wn=${ws%"${ws#?}"} ws=${ws#?}
          # In sh's double quotes, \ escapes only " \ $ and `.
          case $wm$lang$wn in dsh[\"\\\$\`]) ;; dsh*) wn=$wc$wn ;; esac
          wd=$wd$wn
        else
          wd=$wd$wc
        fi ;;
      *)
        [ -z "$wd$wq" ] || wl=$wl$wd$soh
        wd= wq= ;;
    esac
  done
  [ -z "$wd$wq" ] || wl=$wl$wd$soh
}

# git_in_dir ARGS: git in the directory the command runs in, with the command's own -C, -c and
# --git-dir options. Fails when that directory is unknown.
git_in_dir() {
  [ -n "$dir" ] || return 1
  IFS=$soh
  git -C "$dir" $gopts "$@" 2>/dev/null
  gs=$?
  IFS=' '
  return $gs
}
# cfg_get ARGS: sets cv to git config ARGS in the repository; fails when the key is missing, and
# refuses when git cannot read the configuration or the value, so an error never reads as unset.
cfg_get() {
  cv=$(git_in_dir config "$@")
  case $? in
    0) return 0 ;;
    1) return 1 ;;
  esac
  refuse "cannot read git's configuration ($*)"
}
# check_env TEXT: refuses a GIT_ or home variable that env_awk finds in TEXT.
check_env() {
  ev=$(printf '%s' "$1" | awk "$env_awk")
  case $? in
    0) ;;
    3) refuse "$ev" ;;
    *) refuse "the hook could not check the command for git and home variables" ;;
  esac
}
current_branch() {
  b=$(git_in_dir rev-parse --abbrev-ref HEAD) && [ -n "$b" ] && [ "$b" != HEAD ] && printf '%s' "$b"
}

# check_cmd TEXT: each simple command in TEXT, split at ; | & ( ) { } and newlines outside quotes.
# A command substitution, $( ) or sh's backticks, in double quotes too, is checked as commands, and
# the command around it gets a $ where it was, as what it adds cannot be seen. A comment is skipped,
# and so is a heredoc's body, unless its word is unquoted and the body has a substitution: then the
# body is checked as commands.
check_cmd() {
  cs=$1 cur= md=o stk= lastc= hdq=
  while [ -n "$cs" ]; do
    case $md in
      o) pre=${cs%%[\;\|\&\(\)\{\}\<\#\"\'\\\`$nl]*} ;;
      s) pre=${cs%%\'*} ;;
      *) pre=${cs%%[\"\\\`\(]*} ;;
    esac
    cur=$cur$pre cs=${cs#"$pre"}
    case $pre in ?*) lastc=${pre#"${pre%?}"} ;; esac
    [ -n "$cs" ] || break
    ch=${cs%"${cs#?}"} cs=${cs#?}
    case $md$ch in
      s\' | d\") cur=$cur$ch md=o ;;
      o\') cur=$cur$ch; [ "$lang" = cmd ] || md=s ;;
      o\") cur=$cur$ch md=d ;;
      [od]\\ | [od]\`)
        # sh removes a backslash and the newline after it, here but not in single quotes or a
        # quoted heredoc: what comes next carries on from what came before.
        if [ "$ch$lang" = '\sh' ] && [ "${cs%"${cs#?}"}" = "$nl" ]; then
          cs=${cs#?}
          continue
        fi
        if [ "$ch" = "$esc" ]; then
          cur=$cur$ch${cs%"${cs#?}"} cs=${cs#?}
        elif [ "$ch$lang" = '`sh' ]; then
          case $md$stk in
            o[OD]*) check_part "$cur"; sub_end ;;
            o*) backtick_open; cur="$cur \$"; sub_start O ;;
            *) backtick_open; cur="$cur \$"; sub_start D ;;
          esac
        else
          cur=$cur$ch
        fi ;;
      d\() case $cur in *'$') cur=$cur$ch; sub_start d ;; *) cur=$cur$ch ;; esac ;;
      o\()
        # A ( straight after another one, as in $(( or ((, opens arithmetic, and so does any ( inside
        # it: a << there is a shift.
        case $stk in
          a*) sub_start a ;;
          *) if [ "$lastc" = '(' ] && [ -z "$cur" ]; then sub_start a; else cur=$cur$ch; sub_start o; fi ;;
        esac ;;
      o\)) check_part "$cur"; case $stk in [oda]*) sub_end ;; *) cur= ;; esac ;;
      o\#)
        case $lastc in
          '' | [\ \	\;\&\|\(\)] | "$nl") case $cs in *"$nl"*) cs=$nl${cs#*"$nl"} ;; *) cs= ;; esac ;;
          *) cur=$cur$ch ;;
        esac ;;
      o\<)
        cur=$cur$ch
        skip_joins
        case $lang$cs in
          sh\<\<*) cur=$cur'<<' cs=${cs#??} ;; # <<<, a here-string
          sh\<*) cs=${cs#?}; cur=$cur'<'; case $stk in a*) ;; *) heredoc_start ;; esac ;;
        esac ;;
      o"$nl") check_part "$cur"; cur=; heredoc_skip ;;
      *) check_part "$cur"; cur= ;;
    esac
    lastc=$ch
  done
  check_part "$cur"
  while [ -n "$stk" ]; do sub_end; check_part "$cur"; done
  return 0
}
# backtick_open: inside backticks the shell first halves every run of backslashes, even in single
# quotes, and shells differ on what the rest does to a newline. Any such run after this point is refused.
backtick_open() {
  case $cs in *'\\'"$nl"*) refuse "backslashes before a newline inside backticks cannot be read" ;; esac
}
# skip_joins: in sh, takes any backslash and newline at the front of the text off it.
skip_joins() {
  [ "$lang" = sh ] || return 0
  while :; do case $cs in \\"$nl"*) cs=${cs#??} ;; *) return 0 ;; esac; done
}
# heredoc_start: after <<, queues the heredoc's word, if it has one: u or q (unquoted, quoted), - or _ (<<- or <<),
# then the word without its quotes.
heredoc_start() {
  skip_joins
  # A heredoc's word starts with a letter, _, a quote or a backslash: $((1<<3)) is arithmetic.
  hw=${cs#-}
  hw=${hw#"${hw%%[!\ \	]*}"}
  case $hw in [A-Za-z_\'\"\\]*) ;; *) return 0 ;; esac
  hd=_
  case $cs in -*) hd=- cs=${cs#-} cur=$cur- ;; esac
  hb=
  while :; do
    hp=${cs%%[!\ \	]*}
    hb=$hb$hp cs=${cs#"$hp"}
    case $cs in \\"$nl"*) cs=${cs#??} ;; *) break ;; esac
  done
  # The word ends at a blank or an operator outside quotes, and loses one level of quotes.
  hr=$cs hw= hq=u
  while :; do
    hp=${hr%%[\'\"\\\ \	\;\|\&\<\>\(\)$nl]*}
    hw=$hw$hp hr=${hr#"$hp"}
    case $hr in
      \'*) hr=${hr#?} hp=${hr%%\'*} hw=$hw$hp hr=${hr#"$hp"} hr=${hr#\'} hq=q ;;
      \"*)
        hr=${hr#?} hq=q
        while :; do
          hp=${hr%%[\"\\]*} hw=$hw$hp hr=${hr#"$hp"}
          case $hr in
            \\*)
              hr=${hr#?} hc=${hr%"${hr#?}"} hr=${hr#?}
              case $hc in "$nl") ;; [\"\\\$\`]) hw=$hw$hc ;; *) hw=$hw\\$hc ;; esac ;;
            *) hr=${hr#\"}; break ;;
          esac
        done ;;
      \\*)
        hr=${hr#?} hc=${hr%"${hr#?}"} hr=${hr#?}
        case $hc in "$nl") ;; *) hw=$hw$hc hq=q ;; esac ;;
      *) break ;;
    esac
  done
  cur=$cur$hb${cs%"$hr"} cs=$hr
  # The queue is one word to a line, and shells differ on where such a heredoc ends.
  case $hw in *"$nl"*) refuse "a heredoc's word holds a newline" ;; esac
  [ -z "$hw" ] || hdq=$hdq$hq$hd$hw$nl
}
# heredoc_skip: at a newline, takes the queued heredocs' bodies off the text. <<- ends at the word
# after tabs.
heredoc_skip() {
  while [ -n "$hdq" ]; do
    he=${hdq%%"$nl"*} hdq=${hdq#*"$nl"}
    hq=${he%"${he#?}"} he=${he#?}
    hd=${he%"${he#?}"} he=${he#?}
    hbody=
    while [ -n "$cs" ]; do
      case $cs in *"$nl"*) hl=${cs%%"$nl"*} cs=${cs#*"$nl"} ;; *) hl=$cs cs= ;; esac
      # An unquoted heredoc joins a line that ends in an odd run of backslashes to the next.
      hjd=
      while [ "$hq" = u ] && [ -n "$cs" ]; do
        hj=$hl
        while :; do case $hj in *'\\') hj=${hj%??} ;; *) break ;; esac; done
        case $hj in *'\') ;; *) break ;; esac
        # The join leaves the rest of a longer run, which backtick_open could no longer see.
        case $hl in *'\\') case $hbody$hl in *'`'*) refuse "backslashes before a newline inside backticks cannot be read" ;; esac ;; esac
        hl=${hl%?} hjd=1
        case $cs in *"$nl"*) hl=$hl${cs%%"$nl"*} cs=${cs#*"$nl"} ;; *) hl=$hl$cs cs= ;; esac
      done
      [ "$hd" = - ] && hl=${hl#"${hl%%[!	]*}"}
      if [ "$hl" = "$he" ]; then
        # bash ends the heredoc at a word split this way, and dash does not.
        [ -z "$hjd" ] || refuse "shells differ on where this heredoc ends"
        break
      fi
      hbody=$hbody$hl$nl
    done
    case $hq$hbody in u*'$('* | u*'`'*) (check_cmd "$hbody") || exit $? ;; esac
  done
}
# sub_start MODE: a substitution or a group begins; MODE (o, d, or O, D for backticks) is the mode to
# return to, and the command so far is set aside. MODE a is arithmetic, $(( or ((: back to o at its
# end, and a << inside it is a shift, not a heredoc.
sub_start() {
  stk=$1$cur$soh$stk cur= md=o
}
# sub_end: back to the command around it.
sub_end() {
  top=${stk%%"$soh"*} stk=${stk#*"$soh"}
  cur=${top#?}
  case $top in [oOa]*) md=o ;; *) md=d ;; esac
}

# check_part TEXT: one simple command, in words. Wrappers (env, sudo, xargs, Start-Process...) are
# taken off to reach the program; the code a shell or eval is given (bash -c, powershell -Command,
# cmd /c, Invoke-Expression...) is checked as commands.
check_part() {
  words "$1"
  IFS=$soh
  set -- $wl
  IFS=' '
  fromstdin=0 gopts=
  while [ $# -gt 0 ]; do
    case $1 in
      '') shift; continue ;;
      '$'*)
        # PowerShell: $x = <command> runs the command.
        case ${2-} in
          =) shift 2; continue ;;
          =*) w=${2#=}; shift 2; set -- "$w" "$@"; continue ;;
        esac
        case $1 in *=?*) w=${1#*=}; shift; set -- "$w" "$@"; continue ;; *=) shift; continue ;; esac
        # A variable names the program: refuse when what follows reads like one of ours.
        for t; do
          lower "$t"
          case $lc in push | tag | release | merge) refuse "a variable names the program in: $*" ;; esac
        done
        return 0 ;;
      *=*) shift; continue ;; # NAME=value before a command
    esac
    prog "$1"
    case $w in
      then | do | else | elif | if | while | until) shift; continue ;; # a keyword before a command
      env | sudo | doas | command | builtin | exec | nohup | time | nice | noglob | ! | timeout | xargs | \
        eval | iex | invoke-expression | start-process | saps | start)
        [ "$w" = xargs ] && fromstdin=1
        shift
        case $w in
          eval | iex | invoke-expression)
            case "$*" in *'$'*) mentions "$*$cmd" && refuse "$w runs text the hook cannot see: $*" ;; esac ;;
          start-process | saps | start)
            # -ArgumentList 'push origin main' is split as the program will see it.
            t="$*"; IFS=" 	,"; set -- $t; IFS=' ' ;;
        esac
        while [ $# -gt 0 ]; do
          case $1 in
            -u | -g | -C | -n | -L | -P | -d | -E | -s | -a | -k | -I) shift; [ $# -gt 0 ] && shift ;;
            '' | -*) shift ;;
            *) break ;;
          esac
        done
        [ "$w" = timeout ] && [ $# -gt 0 ] && shift # the duration
        case $w in
          eval) (use_lang sh; check_cmd "$*") || exit $?; return 0 ;;
          iex | invoke-expression) (use_lang ps; check_cmd "$*") || exit $?; return 0 ;;
        esac
        continue ;;
      bash | sh | zsh | dash | ksh | ash | mksh | powershell | pwsh | cmd)
        sh=$w
        shift
        while [ $# -gt 0 ]; do
          lower "$1"
          case $sh:$lc in
            powershell:-e | powershell:-ec | powershell:-en* | pwsh:-e | pwsh:-ec | pwsh:-en*)
              refuse "an encoded PowerShell command cannot be read" ;;
            powershell:-f | powershell:-file | pwsh:-f | pwsh:-file) return 0 ;; # a script file: not read
            *:-o | *:-O | *:--rcfile | *:--init-file | *:-executionpolicy | *:-ex | *:-ep | *:-windowstyle | \
              *:-w | *:-workingdirectory | *:-wd | *:-outputformat | *:-of | *:-inputformat | *:-if | \
              *:-configurationname)
              shift; [ $# -gt 0 ] && shift ;;
            *: | *:-* | *:/?) shift ;; # cmd's /c, /k, /s
            *) break ;;
          esac
        done
        [ $# -gt 0 ] || return 0
        case $lc in
          *[\ \	\;\&\|$nl]*) ;;
          *.sh | *.bash | *.ps1 | *.bat | *.cmd) return 0 ;; # a script file: not read
        esac
        case $sh in powershell | pwsh) l=ps ;; cmd) l=cmd ;; *) l=sh ;; esac
        (use_lang $l; check_cmd "$*") || exit $?
        return 0 ;;
    esac
    break
  done
  [ $# -gt 0 ] || return 0
  case $w in
    git) shift; check_git "$@"; return ;;
    gh) shift; check_gh "$@"; return ;;
    cd | chdir | pushd | set-location | sl | push-location) shift; change_dir "$@"; return ;;
  esac
  # A path to git or gh further on is the program, as in & "C:\Program Files\Git\cmd\git.exe" push.
  while [ $# -gt 0 ]; do
    case $1 in
      */[Gg][Ii][Tt] | */[Gg][Ii][Tt].[Ee][Xx][Ee] | *\\[Gg][Ii][Tt] | *\\[Gg][Ii][Tt].[Ee][Xx][Ee])
        shift; check_git "$@"; return ;;
      */[Gg][Hh] | */[Gg][Hh].[Ee][Xx][Ee] | *\\[Gg][Hh] | *\\[Gg][Hh].[Ee][Xx][Ee])
        shift; check_gh "$@"; return ;;
    esac
    shift
  done
}

# change_dir ARGS: follow cd, so a later bare git push is resolved where it runs.
change_dir() {
  while [ $# -gt 0 ]; do case $1 in -) break ;; '' | -*) shift ;; *) break ;; esac; done
  case ${1-} in
    '') dir=$HOME ;;
    -) dir= ;;
    /* | [A-Za-z]:* | \\*) dir=$1 ;;
    '~' | '~/'* | '~\'*) dir=$HOME${1#\~} ;;
    *) [ -n "$dir" ] && dir=$dir/$1 ;;
  esac
}

check_git() {
  while [ $# -gt 0 ]; do
    case $1 in
      --config-env | --config-env=*) refuse "git --config-env takes configuration from a variable the hook cannot read" ;;
      -C | -c | --git-dir | --work-tree | --namespace | --attr-source)
        [ $# -ge 2 ] || return 0
        gopts=$gopts$1$soh$2$soh
        shift 2 ;;
      --*=* | --bare) gopts=$gopts$1$soh; shift ;;
      '' | -*) shift ;;
      *) break ;;
    esac
  done
  [ $# -gt 0 ] || return 0
  lower "$1"
  sub=$lc
  shift
  case $sub in
    *'$'* | *%*) refuse "a variable names the git command" ;;
    push) check_push "$@" ;;
    tag) refuse "git tag: tags are the owner's" ;;
    # Built-in commands: git never lets an alias replace one.
    add | am | apply | bisect | blame | branch | checkout | cherry-pick | clean | clone | commit | config | \
      describe | diff | fetch | grep | init | log | ls-files | ls-remote | merge | merge-base | mv | pull | \
      rebase | reflog | remote | reset | restore | rev-list | rev-parse | revert | rm | show | show-ref | \
      stash | status | switch | symbolic-ref | update-ref | worktree | cat-file | for-each-ref | \
      format-patch | help | version | submodule | shortlog | ls-tree | check-ignore | gc | notes) ;;
    *) check_alias "$sub" "$@" ;;
  esac
}

# check_alias NAME ARGS: a git alias is checked as what it expands to.
check_alias() {
  a=$(git_in_dir config --get "alias.$1") && [ -n "$a" ] || return 0
  shift
  depth=$((depth + 1))
  [ "$depth" -le 5 ] || refuse "git aliases nest too deep to read"
  case $a in
    '!'*) (use_lang sh; check_env "${a#!} $*"; check_cmd "${a#!} $*") || exit $? ;;
    *) (IFS=' 	'; set -- $a "$@"; check_git "$@") || exit $? ;;
  esac
}

check_push() {
  [ "$fromstdin" = 1 ] && refuse "git push under xargs takes arguments the hook cannot see"
  remote= haveremote= nrefs=0 delete= endopts= repo= nofollow=
  while [ $# -gt 0 ]; do
    t=$1
    shift
    case $t in
      '') continue ;;
      *'>' | *'<') [ $# -gt 0 ] && shift; continue ;; # a redirection and its file
      *'>'* | *'<'*) continue ;;
      *'$'* | *%*) refuse "a variable in git push ($t) hides the destination" ;;
    esac
    if [ -z "$endopts" ]; then
      case $t in
        --) endopts=1; continue ;;
        --*)
          # git takes any unambiguous prefix of a long option.
          o=${t%%=*}
          case --no-follow-tags in "$o"*) [ ${#o} -ge 8 ] && { nofollow=1; continue; } ;; esac
          for n in --force --force-with-lease --force-if-includes; do
            case $n in "$o"*) refuse "a force push ($t)" ;; esac
          done
          for n in --mirror --all --branches --tags --follow-tags; do
            case $n in "$o"*) refuse "git push $t pushes main or tags" ;; esac
          done
          # --repo names the remote only when no repository follows: git takes the word after the
          # options first.
          case --repo in "$o"*) if [ ${#o} -ge 5 ]; then
            case $t in *=*) remote=${t#*=} ;; *) remote=${1-}; [ $# -gt 0 ] && shift ;; esac
          fi; continue ;; esac
          case --delete in "$o"*) [ ${#o} -ge 4 ] && delete=1; continue ;; esac
          case $t in *=*) continue ;; esac
          for n in --receive-pack --exec --push-option --recurse-submodules; do
            case $n in "$o"*) [ ${#o} -ge 4 ] && [ $# -gt 0 ] && shift; continue 2 ;; esac
          done
          continue ;;
        -?*)
          c=${t#-}
          case $c in *f*) refuse "a force push ($t)" ;; esac
          case $c in *d*) delete=1 ;; esac
          case $c in *o) [ $# -gt 0 ] && shift ;; esac # -o takes a value
          continue ;;
      esac
    fi
    if [ -z "$haveremote" ]; then
      haveremote=1 remote=$t
      continue
    fi
    nrefs=$((nrefs + 1))
    check_refspec "$t"
  done
  # A file in the repository's remotes/ or branches/ folder, git's older form of a remote, can
  # name its own push destinations.
  lp=$(git_in_dir rev-parse --path-format=absolute --git-path remotes --git-path branches) ||
    refuse "cannot read the repository this git push runs in"
  oifs=$IFS IFS=$nl
  for f in $lp; do
    case $f in /* | [A-Za-z]:*) ;; *) f=$dir/$f ;; esac
    # Globbing only here, where the folder is quoted: a [ or * in its path stays literal.
    set +f
    for e in "$f"/* "$f"/.[!.]* "$f"/..?*; do
      [ -e "$e" ] && refuse "$f holds a remote of git's older form, which can decide where git push goes"
    done
    set -f
  done
  IFS=$oifs
  # push.followTags (from the repository, the user or `git -c`) pushes tags without a flag.
  if [ -z "$nofollow" ] && cfg_get --type=bool --get push.followTags && [ "$cv" = true ]; then
    refuse "push.followTags is on, so this git push also pushes tags"
  fi
  [ "$nrefs" -gt 0 ] || [ -n "$delete" ] || check_bare
}

# check_refspec REFSPEC: [+]<src>[:<dst>], or :<dst> to delete.
check_refspec() {
  r=$1
  case $r in
    +*) refuse "a force push ($r)" ;;
    *'*'*) refuse "a wildcard refspec ($r) can reach main or tags" ;;
  esac
  lower "$r"
  [ "$lc" = tag ] && refuse "git push ... tag <name> pushes a tag"
  [ -n "$repo" ] || git_in_dir rev-parse --git-dir >/dev/null ||
    refuse "cannot read the repository this git push runs in"
  repo=1
  if [ -n "$delete" ]; then
    check_deletion "$r"
    return
  fi
  case $r in
    :) refuse "git push <remote> : pushes every matching branch, main too" ;;
    :*) check_deletion "${r#:}"; return ;;
    *:*) src=${r%%:*} dst=${r#*:} ;;
    *) src=$r dst= ;;
  esac
  if [ -z "$dst" ]; then
    # A source-only refspec goes where a matching remote.<name>.push mapping says.
    cfg_get --get-all "remote.$remote.push" &&
      refuse "remote.$remote.push decides where git push $r goes: name the destination (src:dst)"
    lower "$src"
    case $lc in
      head | @) src=$(current_branch) || refuse "cannot tell which branch HEAD is in git push $r" ;;
    esac
  fi
  full=$(git_in_dir rev-parse --symbolic-full-name "$src")
  lower "$src $full"
  case $lc in *refs/tags/*) refuse "git push $r pushes a tag" ;; esac
  # Under push.default=upstream (or tracking), a branch without a destination goes to the branch
  # it merges from.
  [ -n "$dst" ] || case $full in refs/heads/?*)
    cfg_get --get push.default
    lower "$cv"
    case $lc in upstream | tracking)
      cfg_get --get-all "branch.${full#refs/heads/}.merge"
      oifs=$IFS IFS=$nl
      for m in $cv; do check_dst "$m" "$r"; done
      IFS=$oifs ;;
    esac ;;
  esac
  # Without a destination, git pushes to the source's own full name.
  [ -n "$dst" ] || dst=${full:-$src}
  check_dst "$dst" "$r"
}
check_dst() {
  lower "$1"
  case ${lc#refs/heads/} in main) refuse "git push $2 reaches main" ;; esac
  case $lc in refs/tags/*) refuse "git push $2 writes a tag" ;; esac
}
# check_deletion REF: deleting is let through only for a branch the remote is known to have.
check_deletion() {
  check_dst "$1" ":$1"
  case $remote in '' | */* | *:* | *\\*) refuse "cannot tell what deleting $1 on $remote removes" ;; esac
  git_in_dir show-ref --verify --quiet "refs/remotes/$remote/${1#refs/heads/}" ||
    refuse "deleting $1: it is not a known branch of $remote"
}

# check_bare: a git push without a refspec goes where git's configuration says; ask git.
check_bare() {
  b=$(current_branch) || refuse "a bare git push from a detached or unreadable HEAD"
  lower "$b"
  [ "$lc" = main ] && refuse "git push from main pushes main"
  cfg_get --get-regexp '^push\.default$|^remote\..*\.push$'
  lower "$cv"
  case "$nl$lc$nl" in *"${nl}push.default matching$nl"*) refuse "push.default=matching pushes main too" ;; esac
  case $lc in *.push\ *) refuse "a remote.<name>.push setting decides what a bare git push sends" ;; esac
  # git reads a valueless key, yes, on and any non-zero number as true: let it normalise them,
  # and refuse when it cannot.
  if cfg_get --get-regexp '^remote\..*\.mirror$'; then
    cfg_get --type=bool --get-regexp '^remote\..*\.mirror$'
    case "$nl$cv$nl" in *" true$nl"*) refuse "a mirror remote pushes every ref" ;; esac
  fi
  p=$(git_in_dir rev-parse --abbrev-ref --symbolic-full-name '@{push}') || return 0
  lower "$p"
  case $lc in */main) refuse "git push from $b goes to $p" ;; esac
  return 0
}

check_gh() {
  while [ $# -gt 0 ]; do
    case $1 in
      -R | --repo) shift; [ $# -gt 0 ] && shift ;;
      '' | -*) shift ;;
      *) break ;;
    esac
  done
  [ $# -gt 0 ] || return 0
  lower "$1"
  sub=$lc
  shift
  case $sub in
    *'$'* | *%*) refuse "a variable names the gh command" ;;
    release) refuse "gh release: releases are the owner's" ;;
    pr)
      while [ $# -gt 0 ]; do
        case $1 in -R | --repo) shift; [ $# -gt 0 ] && shift ;; '' | -*) shift ;; *) break ;; esac
      done
      lower "${1-}"
      [ "$lc" = merge ] || return 0
      [ "$fromstdin" = 1 ] && refuse "gh pr merge under xargs takes arguments the hook cannot see"
      for t; do
        case $t in --auto | --auto=* | --admin | --admin=*) refuse "gh pr merge $t: merge through the PR by hand" ;; esac
      done ;;
    api) check_api "$@" ;;
  esac
}

# check_api ARGS: a call that writes (-X/--method other than GET, or fields, which make it a POST)
# on a release or a git ref endpoint, or on one the hook cannot see, is refused. The endpoint is the
# first argument that is not an option or an option's value.
check_api() {
  method= fields= ep= target= hidden=
  while [ $# -gt 0 ]; do
    t=$1
    shift
    case $t in
      -X | --method) method=${1-}; [ $# -gt 0 ] && shift ;;
      -X*) method=${t#-X} ;;
      --method=*) method=${t#*=} ;;
      -f | -F | --field | --raw-field | --input) fields=1; [ $# -gt 0 ] && shift ;;
      -f* | -F* | --field=* | --raw-field=* | --input=*) fields=1 ;;
      -H | --header | -q | --jq | -t | --template | -p | --preview | --hostname | --cache)
        [ $# -gt 0 ] && shift ;;
      -*) ;;
      *) [ -n "$ep" ] || ep=$t ;;
    esac
  done
  case $ep in *'$'* | *%*) hidden=1 ;; esac
  lower "$ep"
  case $lc in *releases* | *git/refs*) target=1 ;; esac
  lower "$method"
  m=$lc
  if [ -z "$m" ]; then
    if [ -n "$fields" ]; then m=post; else m=get; fi
  fi
  case $m in get | head) return 0 ;; esac
  [ "$fromstdin" = 1 ] && refuse "gh api under xargs takes arguments the hook cannot see"
  [ -n "$target$hidden" ] && refuse "gh api $m on a release or a git ref"
  return 0
}

main() {
  depth=0 fromstdin=0 gopts=
  if [ -z "$loaded" ]; then
    case $input in *'\u'* | *'\\\n'*) refuse "the hook could not read this command, and an escape or a line join can spell anything" ;; esac
    mentions "$input" && refuse "the hook could not read this command, and it mentions a push, a tag, a release, a merge or the API"
    exit 0
  fi
  cmd=$jcmd
  # The decoding below must give back what the shell will see. It reads a \u escape other than
  # & < > ' as a space, and a backspace or form feed too, while the shell keeps the character in a
  # word: a # after it is no comment, and escapes can spell a guarded word. Bash also keeps a CR in
  # a word, where PowerShell ends a line. Claude Code escapes only rare control characters this
  # way, so each such escape is refused; in the cwd, every escape but a quote or a slash is.
  # Escaped backslashes are set aside first. A raw separator byte, which no valid JSON holds,
  # would decode as a backslash: refuse it too.
  case $input in *"$soh"*) refuse "the input holds a raw control character" ;; esac
  use_lang sh
  [ "$jtool" = PowerShell ] && use_lang ps
  cwd=$jcwd
  case $cmd$cwd in
    *\\*)
      rest=$(printf '%s' "$cmd" | sed -e 's/\\\\//g' -e 's/\\u0026//g' -e 's/\\u0027//g' -e 's/\\u003[cCeE]//g')
      case $rest in *\\[ubf]*) refuse "the command holds an escape the hook cannot read faithfully" ;; esac
      case $lang$rest in sh*\\r*) refuse "the command holds a carriage return, which Bash keeps in a word" ;; esac
      rest=$(printf '%s' "$cwd" | sed -e 's/\\\\//g' -e 's|\\["/]||g')
      case $rest in *\\*) refuse "the cwd holds an escape the hook cannot read faithfully" ;; esac
      ;;
  esac
  case $cwd$cmd in
    *\\*)
      # Both through one sed; the x keeps a trailing empty line.
      out=$(printf '%s\n%s\n' "$cwd" "$cmd" | unescape; printf x)
      out=${out%x}
      out=${out%"$nl"}
      dir=${out%%"$nl"*} cmd=${out#*"$nl"} ;;
    *) dir=$cwd ;;
  esac
  [ -n "$dir" ] || dir=$PWD
  # git also takes its configuration and repository from the environment (GIT_CONFIG_*, GIT_DIR,
  # HOME for the global file), but the checks below read git with the hook's own, and an alias
  # (git ship) need not say push. A name built from pieces that a plain expansion does not join,
  # or spelt by a command at run time, is beyond the hook, as is a script the command runs.
  check_env "$cmd"
  check_cmd "$cmd"
  exit 0
}

# Nothing guarded can run without one of these words: the common path ends here, before any other
# process starts.
loaded=
if json_load; then
  loaded=1
  case $jcmd in
    *[Gg][Ii][Tt]* | *[Gg][Hh]* | *[Pp][Uu][Ss][Hh]* | *[Tt][Aa][Gg]* | *[Rr][Ee][Ll][Ee][Aa][Ss][Ee]* | \
      *[Mm][Ee][Rr][Gg][Ee]* | *[Pp][Ww][Ss][Hh]* | *[Pp][Oo][Ww][Ee][Rr][Ss][Hh][Ee][Ll][Ll]* | *\\u* | *'\\\n'*) ;;
    *) exit 0 ;;
  esac
fi
# The word separator is \037, not \001: bash 3.2, macOS's sh, uses \001 internally and drops it
# from IFS and expansions, so words never split and a git push went unseen.
soh=$(printf '\037')
# A failure of the hook itself fails closed for the commands it guards, open for the rest.
(main)
status=$?
case $status in 0 | 2) exit "$status" ;; esac
case $input in *'\u'* | *'\\\n'*) ;; *) mentions "$input" || exit 0 ;; esac
printf 'push-guard: the hook failed (status %s) on a command that mentions a push, a tag, a release, a merge or the API. Hand over the command.\n' "$status" >&2
exit 2
