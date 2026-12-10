#!/bin/sh
# Checks push-guard.sh on the spellings it must refuse (exit 2, one line on stderr) and the ones it
# must let through (exit 0). Each case is the hook's JSON input; commands are written JSON-escaped.
set -u
hook="$(cd "$(dirname "$0")" && pwd)/push-guard.sh"
fail() { printf 'push-guard.test: %s\n' "$1" >&2; exit 1; }
tmp=$(mktemp -d) || fail "mktemp failed"
trap 'rm -rf "$tmp"' EXIT

# The owner's own git configuration must not change the outcome.
GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$tmp/gitconfig"
export GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL
: > "$tmp/gitconfig"
g() { git -c user.name=t -c user.email=t@example.com "$@"; }

# onmain: on main. onfeat: on my-branch, with a local tag v1.0 and a known remote branch
# old-feature. upmain: on feat, whose push destination is origin/main (push.default=upstream).
for r in onmain onfeat upmain; do
  mkdir "$tmp/$r" && g -C "$tmp/$r" init -q && g -C "$tmp/$r" checkout -q -b main &&
    g -C "$tmp/$r" commit -q --allow-empty -m init &&
    g -C "$tmp/$r" remote add origin https://example.invalid/r.git || fail "setting up $r failed"
done
g -C "$tmp/onfeat" checkout -q -b my-branch && g -C "$tmp/onfeat" tag v1.0 &&
  g -C "$tmp/onfeat" update-ref refs/remotes/origin/old-feature HEAD &&
  g -C "$tmp/onfeat" config alias.st status &&
  g -C "$tmp/onfeat" config alias.ship "push origin main" &&
  g -C "$tmp/onfeat" config alias.yolo "!git push --force origin my-branch" &&
  g -C "$tmp/onfeat" config alias.split '!git pu\
sh origin main' &&
  g -C "$tmp/onfeat" config alias.envship '!GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=x GIT_CONFIG_VALUE_0=y git status' &&
  g -C "$tmp/onfeat" config alias.h '!HOME=/tmp/h exec' ||
  fail "setting up onfeat failed"
g -C "$tmp/upmain" checkout -q -b feat && g -C "$tmp/upmain" update-ref refs/remotes/origin/main HEAD &&
  g -C "$tmp/upmain" config branch.feat.remote origin &&
  g -C "$tmp/upmain" config branch.feat.merge refs/heads/main &&
  g -C "$tmp/upmain" config push.default upstream || fail "setting up upmain failed"
onmain=$tmp/onmain onfeat=$tmp/onfeat upmain=$tmp/upmain
# onfeat also knows old-feature on a remote named up/stream, and has aliases deep1 to deep7, each
# naming the next. detached: on no branch.
g -C "$onfeat" update-ref refs/remotes/up/stream/old-feature HEAD || fail "setting up up/stream failed"
for i in 1 2 3 4 5 6; do
  g -C "$onfeat" config "alias.deep$i" "deep$((i + 1))" || fail "setting up the aliases failed"
done
g -C "$onfeat" config alias.deep7 status || fail "setting up the aliases failed"
detached=$tmp/detached
g clone -q "$onmain" "$detached" && g -C "$detached" checkout -q --detach || fail "setting up detached failed"
# spaced: on feat, in a directory whose name has a space.
spaced="$tmp/with space"
mkdir "$spaced" && g -C "$spaced" init -q && g -C "$spaced" checkout -q -b feat &&
  g -C "$spaced" commit -q --allow-empty -m init || fail "setting up spaced failed"
# tabbed: on main, in a directory whose name has a tab. twin: on feat, the same name with a space.
# Windows file names cannot hold a tab, so the cases that need them are skipped there.
tabbed="$tmp/x	y" twin="$tmp/x y" tabjson="$tmp/x\\ty"
if ! { mkdir "$tabbed" && g -C "$tabbed" init -q; } 2>/dev/null; then
  case $(uname -s) in
    MINGW* | MSYS* | CYGWIN*) tabbed= ;;
    *) fail "setting up tabbed failed" ;;
  esac
else
  g -C "$tabbed" checkout -q -b main &&
    g -C "$tabbed" commit -q --allow-empty -m init &&
    g -C "$tabbed" remote add origin https://example.invalid/r.git || fail "setting up tabbed failed"
  mkdir "$twin" && g -C "$twin" init -q && g -C "$twin" checkout -q -b feat &&
    g -C "$twin" commit -q --allow-empty -m init || fail "setting up twin failed"
fi

# follow: on feat, with push.followTags on.
follow=$tmp/follow
mkdir "$follow" && g -C "$follow" init -q && g -C "$follow" checkout -q -b feat &&
  g -C "$follow" commit -q --allow-empty -m init &&
  g -C "$follow" remote add origin https://example.invalid/r.git &&
  g -C "$follow" config push.followTags true || fail "setting up follow failed"
# mapped: on feat, where remote.origin.push sends feat to main.
mapped=$tmp/mapped
mkdir "$mapped" && g -C "$mapped" init -q && g -C "$mapped" checkout -q -b feat &&
  g -C "$mapped" commit -q --allow-empty -m init &&
  g -C "$mapped" remote add origin https://example.invalid/r.git &&
  g -C "$mapped" config remote.origin.push refs/heads/feat:refs/heads/main || fail "setting up mapped failed"
# bare, two, odd: on feat; origin's mirror key has no value, is 2, or is not a boolean.
for r in bare two odd; do
  mkdir "$tmp/$r" && g -C "$tmp/$r" init -q && g -C "$tmp/$r" checkout -q -b feat &&
    g -C "$tmp/$r" commit -q --allow-empty -m init &&
    g -C "$tmp/$r" remote add origin https://example.invalid/r.git || fail "setting up $r failed"
done
printf '[remote "origin"]
	mirror
' >> "$tmp/bare/.git/config" &&
  g -C "$tmp/two" config remote.origin.mirror 2 &&
  g -C "$tmp/odd" config remote.origin.mirror maybe || fail "setting up the mirror keys failed"
# legacy, oldbranch: on feat; a remotes/ file maps feat to main, or a branches/ file names main.
# tracking: upmain with push.default=tracking. falsekeys: mirror and push.followTags set false.
# badbool: push.followTags is not a boolean. dotdot, dotone: a remotes/ file named ..x or .x.
# broken: a configuration git cannot parse, so the repository cannot be read.
for r in legacy oldbranch falsekeys badbool dotdot dotone broken; do
  mkdir "$tmp/$r" && g -C "$tmp/$r" init -q && g -C "$tmp/$r" checkout -q -b feat &&
    g -C "$tmp/$r" commit -q --allow-empty -m init || fail "setting up $r failed"
done
mkdir -p "$tmp/legacy/.git/remotes" "$tmp/oldbranch/.git/branches" &&
  printf 'URL: https://example.invalid/r.git
Push: refs/heads/feat:refs/heads/main
' > "$tmp/legacy/.git/remotes/up" &&
  printf 'https://example.invalid/r.git#main
' > "$tmp/oldbranch/.git/branches/up" &&
  g -C "$tmp/falsekeys" remote add origin https://example.invalid/r.git &&
  g -C "$tmp/falsekeys" config remote.origin.mirror false &&
  g -C "$tmp/falsekeys" config push.followTags false &&
  g -C "$tmp/badbool" remote add origin https://example.invalid/r.git &&
  g -C "$tmp/badbool" config push.followTags maybe &&
  mkdir -p "$tmp/dotdot/.git/remotes" "$tmp/dotone/.git/remotes" &&
  printf 'Push: refs/heads/feat:refs/heads/main\n' > "$tmp/dotdot/.git/remotes/..x" &&
  printf 'Push: refs/heads/feat:refs/heads/main\n' > "$tmp/dotone/.git/remotes/.x" &&
  printf '[remote "origin"\n' >> "$tmp/broken/.git/config" || fail "setting up the legacy remotes failed"
# noawk: an awk that fails, in front of the real one.
mkdir "$tmp/noawk" && printf '#!/bin/sh\nexit 1\n' > "$tmp/noawk/awk" && chmod +x "$tmp/noawk/awk" ||
  fail "setting up noawk failed"
tracking=$tmp/tracking
g clone -q "$upmain" "$tracking" &&
  g -C "$tracking" config branch.feat.remote origin &&
  g -C "$tracking" config branch.feat.merge refs/heads/main &&
  g -C "$tracking" config push.default tracking || fail "setting up tracking failed"

n=0
# run WANT COMMAND [CWD [TOOL]]: COMMAND is already JSON-escaped.
run() {
  n=$((n + 1))
  printf '{"session_id":"t","transcript_path":"t","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"command":"%s","description":"d"}}' \
    "${3:-$onfeat}" "${4:-Bash}" "$2" | sh "$hook" 2>"$tmp/err"
  expect "$1" $? "$2"
}
# raw WANT INPUT: INPUT is fed as it is, for the cases where the JSON itself is unusual.
raw() {
  n=$((n + 1))
  printf '%s' "$2" | sh "$hook" 2>"$tmp/err"
  expect "$1" $? "$2"
}
expect() {
  [ "$2" -eq "$1" ] || fail "$3: exit $2, want $1 (stderr: $(cat "$tmp/err"))"
  if [ "$1" -eq 2 ]; then
    [ "$(grep -c '' "$tmp/err")" -eq 1 ] || fail "$3: the reason is not one line: $(cat "$tmp/err")"
  fi
}
refused() { run 2 "$@"; }
allowed() { run 0 "$@"; }

# Pushes whose destination is main.
refused 'git push' "$onmain"
refused 'git push origin' "$onmain"
refused 'git push -u origin' "$onmain"
refused 'git push --set-upstream origin' "$onmain"
refused 'git push origin HEAD' "$onmain"
refused 'git push origin @' "$onmain"
refused 'git push origin main'
refused 'git push origin MAIN'
refused 'git push origin \"main\"'
refused "git push origin 'main'"
refused 'git push origin HEAD:refs/heads/main'
refused 'git push origin HEAD:main'
refused 'git push origin my-branch:main'
refused 'git push origin :main'
refused 'git push origin refs/heads/main'
refused 'git push origin heads/main'
refused 'git push origin --delete main'
refused 'git push origin main 2>&1'
refused 'git push' "$upmain"
refused 'git -c push.default=matching push'
refused "git -C $onmain push"
refused "git --git-dir=$onmain/.git push"
refused "cd $onmain && git push"
refused 'git push origin :'
refused "git push origin 'refs/heads/*:refs/heads/*'"
# Everything at once, or tags.
refused 'git push --mirror origin'
refused 'git push --all origin'
refused 'git push --branches origin'
refused 'git push --tags'
refused 'git push origin --tags'
refused 'git push --follow-tags origin my-branch'
refused 'git -c push.followTags=true push origin my-branch'
run 2 'git push origin feat' "$follow"
run 2 'git push -u origin feat' "$follow"
run 0 'git push --no-follow-tags origin feat' "$follow"
run 0 'git push --no-follow-tag origin feat' "$follow"
run 0 'git push --no-fol origin feat' "$follow"
run 2 'git push --no-fo origin feat' "$follow"
run 2 'git push origin feat' "$mapped"
run 2 'git push origin HEAD' "$mapped"
run 0 'git push origin feat:feat' "$mapped"
run 2 'git push' "$tmp/bare"
run 2 'git push origin' "$tmp/bare"
run 2 'git push' "$tmp/two"
run 2 'git push' "$tmp/odd"
run 2 'git push --repo=origin feat' "$mapped"
refused 'git -c remote.origin.push=refs/heads/my-branch:refs/heads/main push origin my-branch'
run 0 'git push' "$tmp/falsekeys"
run 0 'git push origin feat' "$tmp/falsekeys"
run 2 'git push up feat' "$tmp/legacy"
run 2 'git push origin feat:feat' "$tmp/legacy"
run 2 'git push up' "$tmp/oldbranch"
run 2 'git push origin feat' "$upmain"
run 2 'git push origin HEAD' "$upmain"
run 2 'git push -u origin feat' "$upmain"
run 0 'git push origin feat:feat' "$upmain"
run 2 'git push origin feat' "$tracking"
# git configuration or another repository through environment variables.
refused 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.mirror GIT_CONFIG_VALUE_0=true git push'
refused 'env GIT_CONFIG_PARAMETERS=x git push origin my-branch'
refused 'export GIT_CONFIG_COUNT=1; git push origin my-branch'
refused 'GIT_CONFIG_GLOBAL=/tmp/c git push origin my-branch'
refused 'GIT_DIR=/tmp/x git push origin my-branch'
refused 'git_work_tree=x git push origin my-branch'
run 2 '$env:GIT_CONFIG_COUNT=1; git push origin my-branch' "$onfeat" PowerShell
run 2 'Set-Item env:GIT_DIR x; git push origin my-branch' "$onfeat" PowerShell
allowed 'GIT_TRACE=1 git push origin my-branch'
allowed 'MY_GIT_DIR=1 git push origin my-branch'
refused 'GIT_DIR=/tmp/x git status'
refused 'GIT_CONF\\\nIG_COUNT=1 GIT_CONF\\\nIG_KEY_0=remote.origin.mirror GIT_CONF\\\nIG_VALUE_0=true git push'
refused 'env GIT_\"DIR\"=/tmp/x git push origin my-branch'
refused "env GIT_'DIR'=/tmp/x git push origin my-branch"
refused 'GIT_DIR=/tmp/x git st'
run 2 '$env:GIT_`DIR=\"x\"; git push origin my-branch' "$onfeat" PowerShell
allowed 'git log --merges'
allowed 'GIT_TERMINAL_PROMPT=0 GIT_AUTHOR_NAME=t git push origin my-branch'
# A name built at run time leaves a fragment; a join must not glue a comment onto the next line.
refused 'suffix=DIR; export \"GIT_$suffix=/tmp/x\"; git push origin my-branch'
refused 'printf -v \"GIT_D${x}\" y; git push origin my-branch'
run 2 '[Environment]::SetEnvironmentVariable(\"GIT_\" + \"DIR\", \"x\"); git push origin my-branch' "$onfeat" PowerShell
refused 'git status # a\\\nGIT_DIR=/tmp/x git push origin my-branch'
refused 'printf %s path\\\\\nGIT_DIR=/tmp/x git push origin my-branch'
refused 'GIT_DIR=/tmp/x git push origin my-branch # \\'
# The home directory holds the global configuration.
refused 'HOME=/tmp/h git push origin my-branch'
refused 'env XDG_CONFIG_HOME=/tmp/c git push origin my-branch'
run 2 '$env:USERPROFILE=\"C:\\x\"; git push origin my-branch' "$onfeat" PowerShell
refused 'export HOME; git push origin my-branch'
refused 'printf -v HOME /tmp/h; git push origin my-branch'
run 2 'Set-Item -Path env:HOME -Value C:\\x; git push origin my-branch' "$onfeat" PowerShell
run 2 '[Environment]::SetEnvironmentVariable(\"home\", \"x\"); git push origin my-branch' "$onfeat" PowerShell
refused 'home=/tmp/h git push origin my-branch'
refused 'unset HOME; git push origin my-branch'
refused 'read -r HOME < f; git push origin my-branch'
refused 'set -a; : \"${XDG_CONFIG_HOME:=/tmp/c}\"; git push origin my-branch'
run 2 '${env:HOME} = \"C:/t\"; git push origin my-branch' "$onfeat" PowerShell
run 2 '$env:HOME += \"/t\"; git push origin my-branch' "$onfeat" PowerShell
run 2 'Remove-Item Env:\\HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'Clear-Item Env:XDG_CONFIG_HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'New-Item -Path Env: -Name HOME -Value x; git push origin my-branch' "$onfeat" PowerShell
refused 'env -u XDG_CONFIG_HOME git push origin my-branch'
refused 'env --unset=HOME git push origin my-branch'
run 2 'Set-Item -LiteralPath Environment::XDG_CONFIG_HOME -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'Push-Location Env:; Set-Item XDG_CONFIG_HOME C:/t; Pop-Location; git push origin my-branch' "$onfeat" PowerShell
run 2 'Get-Item Env:XDG_CONFIG_HOME | Set-Item -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
refused 'env -i PATH=/usr/bin -u HOME git push origin my-branch'
# Every way to set a home variable that is not a read, with git in the command.
refused 'HOMEDRIVE=D: git push origin my-branch'
run 2 '$env:HOMEPATH = \"\\x\"; git push origin my-branch' "$onfeat" PowerShell
refused 'v=HOME; export \"$v=/tmp/h\"; git push origin my-branch'
refused 'declare -n r=HOME; r=/tmp/h; git push origin my-branch'
refused 'mapfile -t HOME < f; git push origin my-branch'
refused 'readarray -t XDG_CONFIG_HOME < f; git push origin my-branch'
refused 'export {HOME,X}=/tmp/h; git push origin my-branch'
refused '(( HOME = 0 )); git push origin my-branch'
refused 'let \"HOME = 0\"; git push origin my-branch'
refused '(( x-home=1 )); git push origin my-branch'
refused '(( x-home++ )); git push origin my-branch'
refused 'export $1HOME=/tmp/h; git push origin my-branch'
refused 'export H\"\"OME=/tmp/h; git push origin my-branch'
refused 'export ${x:-HOME}=/tmp/h; git push origin my-branch'
run 2 '$env:HOME, $x = \"C:/t\", 1; git push origin my-branch' "$onfeat" PowerShell
run 2 'Start-Process git -ArgumentList push,origin,my-branch -Environment @{ HOME = \"C:/t\" } -Wait' "$onfeat" PowerShell
run 2 'Set-Variable -Name env:HOME -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
# Accepted refusals: a mention that is not a read, beside git.
refused 'git log --grep=home=pool; git push origin my-branch'
refused 'grep -v HOME notes.txt; git push origin my-branch'
refused 'git push origin my-branch # HOME points to the cache'
refused 'git commit -m \"docs: unset HOME is refused\"'
refused 'rg GIT_CONFIG_COUNT internal/'
allowed 'git log -- lib/home.dart lib/home-screen; git push origin feat/home-screen'
# Reads, other variables and a mention are not a change; without git, a home change is no concern.
allowed 'echo $HOME ${HOME} ${HOME:-/tmp} && git push origin my-branch'
allowed 'GRADLE_USER_HOME=/tmp/g ANDROID_HOME=/opt/sdk git push origin my-branch'
allowed 'HOME=/tmp/h flutter build apk --release'
run 0 'Write-Output $env:USERPROFILE; git push origin my-branch' "$onfeat" PowerShell
run 0 'Get-Item env:USERPROFILE; git push origin my-branch' "$onfeat" PowerShell
run 0 'Test-Path Env:/USERPROFILE; git push origin my-branch' "$onfeat" PowerShell
run 0 'git diff --stat | Set-Content -LiteralPath /home/ci/diff.txt; git push origin my-branch' "$onfeat" PowerShell
run 0 'Get-ChildItem (Join-Path $env:USERPROFILE .gradle); Set-Content -LiteralPath b.txt -Value ok; git push origin my-branch' "$onfeat" PowerShell
allowed 'GIT_LITERAL_PATHSPECS=1 git diff -- lib/l10n'
allowed 'git log --grep=GIT_TRACE'
# A name in pieces that an empty expansion, a quote, an escape or cmd's ^ joins again.
refused 'export $1GIT_CONFIG_COUNT=1 $1GIT_CONFIG_KEY_0=remote.origin.mirror $1GIT_CONFIG_VALUE_0=true; git push'
refused 'export $e\"GIT_DIR\"=/tmp/x; git push origin my-branch'
refused 'export G\\IT_CONFIG_COUNT=1 G\\IT_CONFIG_KEY_0=remote.origin.mirror G\\IT_CONFIG_VALUE_0=true; git push'
refused 'env G\\IT_DIR=/tmp/x git push origin my-branch'
refused 'export HO\\ME=/tmp/h; git push origin my-branch'
refused 'HOME=/tmp/h g\\it push origin my-branch'
refused 'G\\\nIT_DIR=/tmp/x git push origin my-branch'
refused 'HO\\\nME=/tmp/h git push origin my-branch'
refused 'export G{,}IT_CONFIG_COUNT=1 G{,}IT_CONFIG_KEY_0=remote.origin.mirror G{,}IT_CONFIG_VALUE_0=true; git push'
refused 'export GIT_{TRACE,DIR}=/tmp/x; git push origin my-branch'
refused 'export {HO,}ME=/tmp/h; git push origin my-branch'
refused 'echo $GIT_DIR; git status'
run 2 'Write-Output $env:GIT_DIR; git status' "$onfeat" PowerShell
run 2 '$env:GIT_DIR <##> = \"x\"; git push origin my-branch' "$onfeat" PowerShell
run 2 '$env:HOME <# c #> = \"C:/t\"; git push origin my-branch' "$onfeat" PowerShell
run 2 'foreach ($env:HOME in \"C:/t\") { git push origin my-branch }' "$onfeat" PowerShell
run 2 'rmdir env:HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'rd env:HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'Microsoft.PowerShell.Management\\Set-Item env:HOME C:/t; git push origin my-branch' "$onfeat" PowerShell
refused 'git envship'
refused 'LC_ALL=x git --config-env=alias.ship=LC_ALL ship'
refused 'git --config-env push.followTags=LC_ALL push origin my-branch'
run 2 'git push origin feat' "$tmp/badbool"
run 2 "git -C ../legacy push up feat" "$tmp/falsekeys"
allowed 'ls /home && git status'
allowed 'git add home/ src/home'
run 0 'Get-ChildItem C:\\src\\home\\lib; git status' "$onfeat" PowerShell
allowed 'cat .git_archival.txt docs/git_notes.md; git status'
refused 'export G$()IT_DIR=/tmp/x; git push origin my-branch'
refused 'export G`true`IT_DIR=/tmp/x; git push origin my-branch'
run 2 'set -Name env:HOME -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'clc env:HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'New-PSDrive -Name E2 -PSProvider Environment -Root \"\"; Set-Item E2:HOME C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'mount E2 Environment \"\"; Set-Item E2:HOME C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'Set-Item Env:/GIT_CONFIG_COUNT 1; git push origin my-branch' "$onfeat" PowerShell
run 2 'Set-Item Env:\\GIT_DIR x; git push origin my-branch' "$onfeat" PowerShell
run 0 'Write-Output $env:USERPROFILE, $env:APPDATA; git status' "$onfeat" PowerShell
run 2 '$env:HOME, $x = \"C:/t\", 1; git status' "$onfeat" PowerShell
run 2 '\"G$(($null))IT_DIR\" | Out-Null; [Environment]::SetEnvironmentVariable(\"G$(($null))IT_DIR\", \"x\"); git status' "$onfeat" PowerShell
# A name stuck to an option, a cleared environment, more pieces, and escapes beside git.
refused 'printf -vHOME /tmp/h; git push origin my-branch'
refused 'env -uHOME git push origin my-branch'
refused 'env -uXDG_CONFIG_HOME git push origin my-branch'
refused 'env -SGIT_DIR=/tmp/x git push origin my-branch'
refused 'env -i git push origin my-branch'
refused 'env - PATH=/usr/bin git push origin my-branch'
refused 'sudo -H git push origin my-branch'
refused 'su - -c \"git push origin my-branch\"'
allowed 'env FOO=1 git status && sudo -u ci true'
refused 'export G$( (:) )IT_DIR=/tmp/x; git push origin my-branch'
refused 'export H$( (:) )OME=/tmp/h; git push origin my-branch'
refused 'export \"G\"{,}\"IT_DIR=/tmp/x\"; git push origin my-branch'
refused 'export G${x,}IT_DIR=/tmp/x; git push origin my-branch'
refused 'export H${x//,}OME=/tmp/h; git push origin my-branch'
refused 'cmd /c \"set GI%PATH:~0,0%T_DIR=x&& git push origin my-branch\"'
refused 'export $'"'"'\\x47IT_DIR=/tmp/x'"'"'; git push origin my-branch'
refused 'export $'"'"'H\\x4fME=/tmp/h'"'"'; git push origin my-branch'
refused 'export G{I..I}T_DIR=/tmp/x; git push origin my-branch'
allowed 'git commit -m $'"'"'one\\ntwo'"'"''
allowed 'for i in {1..3}; do git status; done'
refused 'git h git push origin my-branch'
run 2 'git push --repo=x origin my-branch' "$mapped"
run 2 'git push --repo=x origin' "$onmain"
run 2 'git push ..x feat' "$tmp/dotdot"
# A [ in the repository's path is not a pattern that finds a sibling folder instead. Git Bash does
# not convert a path with a [ for git, so the case runs elsewhere.
case $(uname -s) in
  MINGW* | MSYS* | CYGWIN*) ;;
  *)
    mkdir -p "$tmp/br/x/.git/remotes" "$tmp/br/[x]" && g -C "$tmp/br/[x]" init -q &&
      g -C "$tmp/br/[x]" checkout -q -b feat && g -C "$tmp/br/[x]" commit -q --allow-empty -m init &&
      mkdir -p "$tmp/br/[x]/.git/remotes" &&
      printf 'Push: refs/heads/feat:refs/heads/main\n' > "$tmp/br/[x]/.git/remotes/up" ||
      fail "setting up br failed"
    run 2 'git push up feat' "$tmp/br/[x]"
    ;;
esac
run 2 'git push .x feat' "$tmp/dotone"
run 2 'git push origin feat' "$tmp/broken"
# A Go table test written through a quoted heredoc, beside git.
allowed 'cat > c_test.go <<'"'"'EOF'"'"'\nvar a = []string{\"a\", \"b\"}\nvar b = []string{\"a\", \"b\"}\nvar c = []string{\"a\", \"b\"}\nvar d = []string{\"a\", \"b\"}\nvar e = []string{\"a\", \"b\"}\nEOF\ngit add c_test.go'
# cmd's %...% stops at a statement, an unclosed $( keeps the rest, quoted blanks in a group count.
refused 'a=%;HOME=/tmp/h;b=%;git push origin my-branch'
refused 'a=%\nHOME=/tmp/h\nb=%\ngit push origin my-branch'
refused 'git commit -m '"'"'handle a lone $( in templates'"'"' && export G$(:)IT_DIR=/tmp/x && git push origin my-branch'
refused 'echo '"'"'$('"'"'; export H$(:)OME=/tmp/h; git push origin my-branch'
refused 'export G{\"x y\",I}T_DIR=/tmp/x; git push origin my-branch'
refused 'export G{x\\ y,I}T_DIR=/tmp/x; git push origin my-branch'
refused 'export H{\"x y\",O}ME=/tmp/h; git push origin my-branch'
refused 'export G${x}{I,}${x}T_DIR=/tmp/x; git push origin my-branch'
refused 'export G$(: \")\")IT_DIR=/tmp/x; git push origin my-branch'
run 2 '$env:HOME,\n$x = \"C:/t\", 1; git push origin my-branch' "$onfeat" PowerShell
run 2 '$env:HOME, <#;#> $x = \"C:/t\", 1; git push origin my-branch' "$onfeat" PowerShell
# The markers read the joined lines too, and an escaped quote inside $'...'.
refused 'export $\\\n'"'"'\\x47IT_DIR=/tmp/x'"'"'; git push origin my-branch'
refused 'export G{I.\\\n.I}T_DIR=/tmp/x; git push origin my-branch'
refused 'source /dev/stdin <<< $'"'"'x=\\'"'"'1\\'"'"'; export \\x47IT_DIR=/tmp/x'"'"'; git push origin my-branch'
refused 'export G${x}{I..I}${x}T_DIR=/tmp/x; git push origin my-branch'
refused 'export G$(case a in a) ;; esac)IT_DIR=/tmp/x; git push origin my-branch'
refused 'sudo -u ci -H git push origin my-branch'
refused 'su ci -c \"git push origin my-branch\"'
refused 'doas git push origin my-branch'
refused 'env --ignore-env git push origin my-branch'
# Ordinary Go and shell work beside git.
allowed 'go test -run TestParse/single-digit_input ./...'
allowed 'env CGO_ENABLED=0 go build -trimpath ./... && git status'
allowed 'env GOFLAGS=-mod=mod go test -timeout 60s ./... && git status'
allowed 'cat > Dockerfile <<'"'"'EOF'"'"'\nFROM golang:1.22\nENV CGO_ENABLED=0\nRUN go build -trimpath -o /app .\nEOF\ngit add Dockerfile'
allowed 'git ls-files -z | while IFS= read -r -d $'"'"'\\0'"'"' f; do echo \"$f\"; done'
allowed 'ls C:/git_work; git status'
allowed 'scp host:/git_backup . && git status'
# The check fails closed when awk cannot run.
(PATH="$tmp/noawk:$PATH"; export PATH; run 2 'git status') || exit 1
grep -q 'could not check' "$tmp/err" || fail "a failing awk is not reported: $(cat "$tmp/err")"
refused 'export GI${x}T_DIR=/tmp/x; git push origin my-branch'
refused 'export GI${x:-}T_DIR=/tmp/x; git push origin my-branch'
refused 'export GI${x//a/b}T_DIR=/tmp/x; git push origin my-branch'
refused 'export ${x:-GIT_DIR}=/tmp/x; git push origin my-branch'
refused 'cmd /c \"set GI^T_DIR=x&& git push origin my-branch\"'
refused 'cmd /c \"set GI%x%T_DIR=x&& git push origin my-branch\"'
run 2 '[Environment]::SetEnvironmentVariable(\"$e`GIT_DIR\", \"x\"); git push origin my-branch' "$onfeat" PowerShell
# Settings whose value is a command can run a push of their own.
refused 'GIT_EDITOR=\"git push origin main;:\" git commit --allow-empty'
refused 'GIT_PAGER=cat git log'
refused 'GIT_SSH_COMMAND=ssh git fetch'
refused 'git push origin tag v1.0'
refused 'git push origin refs/tags/v1.0'
refused 'git push origin v1.0'
refused 'git push origin --delete v1.0'
# Force pushes of any kind.
refused 'git push --force origin my-branch'
refused 'git push -f origin my-branch'
refused 'git push origin my-branch -f'
refused 'git push -uf origin my-branch'
refused 'git push origin +my-branch'
refused 'git push origin +HEAD:my-branch'
# What a bare push sends is decided by configuration, or cannot be told.
refused 'git -c remote.origin.push=HEAD:refs/heads/x push'
refused 'git -c remote.origin.mirror=true push'
refused 'git push' "$detached"
# Deleting is let through only for a branch the remote is known to have.
refused 'git push origin --delete no-such-branch'
refused 'git push up/stream --delete old-feature'
refused 'git push --repo=origin https://example.invalid/r.git --delete old-feature'
refused 'git push --force-with-lease origin my-branch'
refused 'git push --force-with-lease=my-branch:abc origin my-branch'
refused 'git push --force-if-includes origin my-branch'
refused 'git push --forc origin my-branch'
# Destinations the hook cannot see are refused.
refused 'git push origin $BRANCH'
refused 'git push origin $(git branch --show-current)'
refused 'git push origin `git branch --show-current`'
refused 'echo main | xargs git push origin'
refused 'git $sub origin main'
refused '$git push origin main'
refused 'eval $cmd; echo pushed'
refused 'iex $cmd; echo pushed' . PowerShell
refused 'echo 5 | xargs gh pr merge'
refused 'echo x | xargs gh api -X POST repos/o/r/pulls'
refused 'gh api -X POST repos/o/r/$path'
# Tags and releases.
refused 'git tag v1.1'
refused 'git tag -a v1.1 -m release'
refused 'git tag -l'
refused 'gh release create v1.0'
refused 'gh release list'
refused 'gh pr merge 5 --auto --merge'
refused 'gh pr merge 5 --merge --admin'
refused 'gh -R o/r pr merge 5 --admin'
refused 'gh pr -R o/r merge 5 --auto'
refused 'gh api -X POST repos/o/r/releases'
refused 'gh api --method PATCH repos/o/r/releases/1'
refused 'gh api --method=PUT repos/o/r/git/refs/heads/main'
refused 'gh api -XDELETE repos/o/r/git/refs/heads/main'
refused 'gh api repos/o/r/git/refs -f ref=refs/heads/main -f sha=abc'
refused 'gh api repos/o/r/releases -F tag_name=v1'
refused 'gh api repos/o/r/releases --input body.json'
refused 'gh api -H \"Accept: application/json\" -X POST repos/o/r/releases'
refused 'gh api --jq .ref -f ref=refs/heads/x repos/o/r/git/refs'
# Compound commands and wrappers.
refused 'git status && git push origin main'
refused 'git status || git push origin main'
refused 'git status; git push origin main'
refused 'git status | git push origin main'
refused 'git status\ngit push origin main'
refused 'git status\r\ngit tag v2'
refused 'git push origin \\\nmain'
# A backslash before a newline is removed in sh at the top level and in double quotes, so it joins
# the halves of a word.
refused 'git pu\\\nsh origin main'
refused 'gi\\\nt push origin main'
refused 'gi\\\nt pu\\\nsh origin main'
refused 'git push origin ma\\\nin'
refused 'git push origin \"ma\\\nin\"'
refused 'git status \\\n; git push origin main'
refused 'echo $(git pu\\\nsh origin main)'
refused 'echo \"$\\\n(git push origin main)\"'
refused "bash -c 'git pu\\\\\\nsh origin main'"
# An even run of backslashes does not join, and a comment ends at its newline whatever precedes it.
refused 'echo a\\\\\ngit push origin main'
refused 'git status # a\\\ngit push origin main'
allowed 'git status # a\\\ngit status'
# The joined text is what counts: a # in the middle of a word is no comment.
refused 'echo x\\\n#y; git push origin main'
allowed 'git status \\\n# ; git push origin main'
# In single quotes both stay.
allowed "git push origin 'ma\\\\\\nin'"
allowed "echo 'a\\\\\\nb; git push origin main'"
# A quoted heredoc keeps them, so the line after one can end it; an unquoted heredoc joins.
refused "cat <<'EOF'\\nfoo\\\\\\nEOF\\ngit push origin main"
refused 'cat <<\"EOF\"\nfoo\\\nEOF\ngit push origin main'
allowed 'cat <<EOF\nfoo\\\nEOF\ngit push origin main\nEOF\ngit status'
refused 'cat <<EOF\nfoo\\\\\nEOF\ngit push origin main'
refused 'cat <<EOF\n$(git pu\\\nsh origin main)\nEOF'
refused 'cat <<EOF\n$\\\n(git push origin main)\nEOF'
allowed "cat <<'EOF'\\n\$\\\\\\n(git push origin main)\\nEOF"
# The operator and the word can be split too.
refused 'cat <<E\\\nOF\nx\nEOF\ngit push origin main'
allowed 'cat <<E\\\nOF\ngit push origin main\nEOF\ngit status'
refused 'cat <<\"E\\\nOF\"\nx\nEOF\ngit push origin main'
allowed 'cat <\\\n<EOF\ngit push origin main\nEOF\ngit status'
refused "cat <\\\\\\n<EOF\\n'\\nEOF\\ngit push origin main"
allowed 'cat <<\\\nEOF\ngit tag v1\nEOF\ngit status'
allowed 'cat <<-\\\nEOF\ngit tag v1\nEOF\ngit status'
allowed 'cat << \\\nEOF\ngit tag v1\nEOF\ngit status'
# bash ends a heredoc at a word split by a join, and dash reads on: the hook refuses to guess.
refused 'cat <<EOF\nx\nE\\\nOF\ngit status'
refused "cat <<EOF\\nE\\\\\\nOF\\n'\\nEOF\\ngit push origin main"
allowed 'cat <<-EOF\n\tfoo\\\n\tEOF\ngit push origin main\n\tEOF\ngit status'
# Backticks, eval, aliases, arithmetic and a nested shell.
refused 'echo `git pu\\\nsh origin main`'
refused 'echo `git pu\\\\\nsh origin main`'
refused 'echo `git status\\\\\\\ngit push origin main`'
refused 'echo `git status\\\\\\\\\ngit push origin main`'
refused 'echo `echo $(git pu\\\\\nsh origin main)`'
grep -q 'inside backticks' "$tmp/err" || fail "the nested join was refused for another reason: $(cat "$tmp/err")"
allowed 'echo `git status \\\n--short`'
refused "echo \`bash -c 'git pu\\\\\\\\\\nsh origin main'\`"
grep -q 'inside backticks' "$tmp/err" || fail "the join in single quotes was refused for another reason: $(cat "$tmp/err")"
refused 'cat <<EOF\n`git pu\\\\\\\nsh origin main`\nEOF'
grep -q 'inside backticks' "$tmp/err" || fail "the run in a heredoc body was refused for another reason: $(cat "$tmp/err")"
allowed 'cat <<EOF\n`date` x\\\ny\nEOF'
refused 'echo `cat <<E\\\\\nOF\nx\nEOF\ngit push origin main`'
grep -q 'inside backticks' "$tmp/err" || fail "the join in a heredoc word was refused for another reason: $(cat "$tmp/err")"
refused "eval 'git pu\\\\\\nsh origin main'"
refused 'git split'
refused 'echo $(\\\n(1<<x))\ngit push origin main'
refused 'cat <\\\n<\\\n<x\ngit push origin main'
refused "powershell -Command 'git status\\\\\\ngit push origin main'"
# Input the hook cannot read is refused when it holds a line join, which can spell a guarded word.
raw 2 '{"tool_input":{"command":"gi\\\nt pu\\\nsh origin main"}'
# PowerShell has no such join: a backslash is an ordinary character, and the newline ends the line.
refused 'git status \\\ngit push origin main' . PowerShell
allowed 'echo a\\\nb' . PowerShell
refused 'git push origin `\r\nmain' . PowerShell
refused 'GIT_TRACE=1 git push origin main'
refused 'env GIT_TRACE=1 git push origin main'
refused 'sudo git push origin main'
refused 'GIT push origin main'
refused "bash -c 'git push origin main'"
refused 'sh -c \"git tag v2\"'
refused 'bash -lc \"git status; git push --force origin my-branch\"'
refused 'powershell -NoProfile -Command \"git push --force origin my-branch\"' . PowerShell
refused "pwsh -c 'gh release create v2'" . PowerShell
refused 'powershell -EncodedCommand ZwBpAHQA' . PowerShell
refused 'cmd /c git push origin main' . PowerShell
refused '& git push origin main' . PowerShell
refused '& \"C:\\Program Files\\Git\\cmd\\git.exe\" push origin main' . PowerShell
refused 'strace -f /usr/bin/git push origin main'
refused 'git push origin main; if ($?) { echo ok }' . PowerShell
refused '$out = git push origin main' . PowerShell
refused "Start-Process git -ArgumentList 'push','origin','main'" . PowerShell
refused 'Invoke-Expression \"git tag v3\"' . PowerShell
# Command substitutions run, in double quotes too; a comment ends at the line's end.
refused 'echo \"$(git push origin main)\"'
refused 'echo \"`git tag v2`\"'
refused 'git commit -m \"x $(date) y\" && git push origin main'
refused 'git push origin \"$(git branch --show-current)\"'
refused "git commit -m 'a; b' && git push origin main"
refused "git status # don't\\ngit push origin main"
refused 'echo ${#x}; git push origin main'
refused 'cd \"C:\\x\\\"; git push origin main' . PowerShell
# A heredoc's body is text up to its word; what follows it is read again.
refused 'cat <<EOF >body.md\nhi\nEOF\ngit push origin main'
refused 'cat <<EOF; git push origin main\nhi\nEOF'
refused 'cat <<EOF\n$(git push origin main)\nEOF'
# A keyword before a command.
refused 'if true; then git push origin main; fi'
refused 'while true; do git tag v1; done'
refused 'if false; then :; else git push origin main; fi'
refused 'if false; then :; elif git push origin main; then :; fi'
refused 'if git push origin main; then :; fi'
refused 'until git tag v1; do :; done'
allowed 'if true; then git status; else git log; fi'
# Git aliases are expanded.
refused 'git ship'
refused 'git yolo'
refused 'git deep1'

# Allowed: feature-branch pushes and ordinary commands.
allowed 'git push -u origin my-branch'
allowed 'git push origin my-branch'
allowed 'git push --set-upstream origin my-branch'
allowed 'git push -u origin HEAD'
allowed 'git push origin HEAD:my-branch'
allowed 'git push origin hrn/guard-hook:guard-hook'
allowed 'git push'
allowed 'git push origin'
allowed 'git push origin --delete old-feature'
allowed 'git push -o ci.skip origin --delete old-feature'
allowed 'git push --receive-pack git-receive-pack origin --delete old-feature'
allowed 'git push -u origin my-branch 2>&1 | tail -5'
allowed 'git status'
allowed 'git st'
allowed 'git log --oneline -5'
allowed 'git checkout main && git pull origin main'
allowed 'git fetch --tags origin'
allowed 'git log --grep=tag'
allowed 'git commit -m \"explain why we never git push to main\"'
allowed 'grep -rn \"git push origin main\" .'
allowed 'echo git push origin main'
# Quoted text is not a command.
allowed 'git commit -m \"docs: guard (git tag, git push)\"'
allowed 'gh pr create --title x --body \"refuses \\`git tag\\`\"'
allowed 'echo \"ok; git push origin main\"'
allowed 'git commit -m \"line one\nline two; git push origin main\"'
allowed "bash -c \\\"git commit -m 'x; git push origin main'\\\""
allowed 'echo \"a`; git tag b\"' . PowerShell
allowed "git commit -F - <<EOF\\ngit tag v1 is the owner's step\\nEOF\\ngit status"
allowed "gh pr create --title x --body-file - <<'EOF'\\nRefuses \`git push origin main\`; (and git tag).\\nEOF"
refused 'cat <<-EOF >x\n\tgit tag v1\n\tEOF\ngit push origin main'
refused 'cat <<A <<B\nx\nA\ny\nB\ngit push origin main'
refused 'cat <<<\"x\"; git push origin main'
refused 'x=$((1<<3))\ngit push origin main'
# << in arithmetic is a shift, whatever follows it; a heredoc's word may start with a letter.
refused 'x=$((1<<n))\ngit push origin main'
refused 'x=$((a<<b))\ngit push origin main'
refused '((x<<y))\ngit push origin main'
refused 'echo $((1<<bits)); git tag v1'
refused 'echo \"$((1<<n))\"\ngit push origin main'
refused 'echo $(( (1<<n) + $(date) ))\ngit push origin main'
allowed 'echo $((1<<n))'
allowed 'cat <<n\ngit push origin main\nn\ngit status'
refused 'cat <<EOF\nx\nEOF\ngit push origin main'
refused 'cmd=\"git push origin main\"; eval $cmd'
refused 'git status \u0026\u0026 git push origin main'
allowed 'cat <<A <<B\ngit tag x\nA\ngit push origin main\nB\ngit status'
allowed 'cat <<A <<B\nx\nB\ngit push origin main\nA\ngit status'
allowed 'cat <<\"EOF\"\ngit push origin main\nEOF'
allowed 'eval \"$(echo git status)\"' "$tmp/push/clone"
allowed 'echo push'
allowed 'go test ./...'
allowed 'go vet ./... && go build ./...'
allowed 'gh pr create --title x --body-file body.md'
allowed 'gh pr merge 5 --merge --delete-branch --match-head-commit abc'
allowed 'gh pr view 5'
allowed 'gh api repos/o/r/releases'
allowed 'gh api -X GET repos/o/r/git/refs -f per_page=5'
allowed 'gh api repos/o/r/pulls'
allowed "gh api graphql -f query='query(\$owner:String!){viewer{login}}' -F owner=x"
allowed 'gh api repos/o/r/issues/1/comments -f body=\"see releases\"'
allowed '$env:GIT_TERMINAL_PROMPT = \"0\"; git status' . PowerShell
allowed 'Get-ChildItem -Recurse | Select-String push' . PowerShell
allowed ''
# A quoted path with a space is one word.
allowed "cd \\\"$spaced\\\" && git push origin feat"
allowed "git -C \\\"$spaced\\\" push origin feat"
# A tab in quotes is part of the word, so this is not the directory with a space in that place.
if [ -n "$tabbed" ]; then
  refused "cd \\\"$tabjson\\\" && git push"
  refused "git -C \\\"$tabjson\\\" push"
  refused "cd '$tabjson' && git push"
  allowed "cd \\\"$twin\\\" && git push"
fi
allowed 'git commit -m \"a\tb; git push origin main\"'
# Outside quotes a tab ends a word, and a # after one starts a comment.
refused 'git\tpush origin main'
refused 'git push\torigin\tmain'
refused 'git push origin main\t'
refused '\tgit tag v1'
allowed 'git push origin\tmy-branch'
allowed 'git status\t# ; git push origin main'
refused 'Start-Process git -ArgumentList \"push\torigin\tmain\"' . PowerShell
refused 'bash -c \"git\ttag\tv1.sh\"'
refused 'bash -c \"git\tpush origin main\"'
refused 'eval \"git\tpush origin main\"'
# A heredoc's word ends at a blank outside quotes only, and what follows the body is read again.
refused 'cat <<EOF\t>x\nbody\nEOF\ngit push origin main'
refused 'cat <<\"a\tb\"\nx\na\tb\ngit push origin main'
refused 'cat <<\"a b\"\nx\na b\ngit push origin main'
refused "cat <<'a b'\\nx\\na b\\ngit push origin main"
refused 'cat <<a\\ b\nx\na b\ngit push origin main'
refused 'cat <<\"a\\\"b\"\nx\na\"b\ngit push origin main'
refused 'cat <<\"a\nb\"\nX\na\nb\ngit push origin main'
refused "cat <<'a\\nb'\\nX\\na\\nb\\ngit push origin main"
refused 'git push origin main <<\"a'
refused "git push origin main <<'a"
refused 'git push origin main <<a\\'
refused 'git push origin main <<\"a\\'
allowed 'cat <<\"a\tb\"\ngit push origin main\na\tb\ngit status'
allowed 'cat <<\"a b\"\ngit push origin main\na\ngit tag v1\na b\ngit status'
# <<- takes off leading tabs only, so a line indented with a space does not end the heredoc.
allowed 'cat <<-EOF\n  EOF\ngit push origin main\nEOF'
allowed 'cat <<-EOF\n \tEOF\ngit push origin main\nEOF'
refused 'cat <<-EOF\n\t\tEOF\ngit push origin main'
refused 'cat <<\tEOF\nx\nEOF\ngit push origin main'

# The input itself: pretty-printed JSON is read; input the hook cannot read is refused only when
# it mentions a push, a tag, a release, a merge or the API.
raw 2 '{
  "cwd": "'"$onfeat"'",
  "tool_name": "Bash",
  "tool_input": {
    "command": "git push origin main"
  }
}'
raw 2 'not json: git push origin main'
raw 2 '{"tool_input":{"command":"git push origin main'
raw 2 '{"tool_input":{"command":null},"note":"release"}'
raw 0 'not json: ls -la'
raw 0 '{"tool_input":{"command":"ls -la'
raw 0 ''
# The command is tool_input.command, and the cwd and tool name are top-level: a key of that name
# anywhere else is not them, before or after the real one.
raw 2 '{"cwd":"'"$onfeat"'","meta":{"command":"ls"},"tool_input":{"command":"git push origin main"}}'
raw 2 '{"cwd":"'"$onfeat"'","command":"ls","tool_input":{"command":"git push origin main"}}'
raw 2 '{"cwd":"'"$onfeat"'","list":[1,{"command":"ls"},[true]],"tool_input":{"command":"git push origin main"}}'
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"options":{"command":"ls"},"command":"git push origin main"}}'
raw 0 '{"cwd":"'"$onfeat"'","meta":{"command":"git tag v1"},"tool_input":{"command":"git status"}}'
raw 0 '{"cwd":"'"$onfeat"'","tool_input":{"command":"git status","options":{"command":"git tag v1"}}}'
raw 2 '{"meta":{"cwd":"'"$onfeat"'"},"cwd":"'"$onmain"'","tool_input":{"command":"git push"}}'
raw 0 '{"tool_input":{"cwd":"'"$onmain"'","command":"git push"},"cwd":"'"$onfeat"'"}'
raw 2 '{"cwd":"'"$onfeat"'","meta":{"tool_name":"PowerShell"},"tool_name":"Bash","tool_input":{"command":"echo `git tag v2`"}}'
# Other values are skipped whole: brackets and escaped quotes in a string, numbers and literals.
raw 2 '{"cwd":"'"$onfeat"'","note":"}{\"][,","n":1.5,"b":false,"z":null,"e":{},"a":[],"tool_input":{"command":"git push origin main"}}'
# A command anywhere but tool_input is no command: refused only when it mentions a guarded word.
raw 2 '{"command":"git push origin main"}'
raw 0 '{"command":"ls -la"}'
raw 0 '{"tool_input":"ls -la"}'
raw 2 '{"tool_input":"git push origin main"}'
raw 2 '{"tool_input":{"options":{"command":"git push origin main"}}}'
raw 0 '{}'
# These must be read: the command mentions a push, so input the hook cannot read would be refused.
ok='"tool_input":{"command":"echo push"}'
raw 0 '{"list":[1,{"command":"ls"},[true]],'"$ok"'}'
raw 0 '{"note":"}{\"][,","n":1.5,"b":false,"z":null,"e":{},"a":[],'"$ok"'}'
raw 0 '{"note":"C:\\","other":"a\\\"b",'"$ok"'}'
raw 0 '{"x":"tool_input","y":"command",'"$ok"'}'
raw 0 '{
  "meta": {
    "command": "git tag v1"
  },
  "list": [
    1,
    "two"
  ],
  "tool_input": {
    "command": "echo push"
  }
}'
raw 0 '{"a" : 1 , "tool_input" : { "b" : 2 , "command" : "echo push" } }'
tab=$(printf '\t') cr=$(printf '\r')
raw 0 "{$cr
$tab\"a\"$tab:${tab}1$tab,$cr
$tab\"tool_input\":{\"command\":\"echo push\"}$cr
}"
# A repeated key is read as a JSON parser reads it: the last one.
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"command":"ls","command":"git push origin main"}}'
grep -q 'reaches main' "$tmp/err" || fail "the repeated key was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"command":"ls"},"tool_input":{"command":"git push origin main"}}'
grep -q 'reaches main' "$tmp/err" || fail "the repeated object was refused for another reason: $(cat "$tmp/err")"
raw 0 '{"cwd":"'"$onfeat"'","tool_input":{"command":"git push origin main","command":"echo push"}}'
# A key is compared whole: one that only starts with a name the hook reads is another key.
raw 0 '{"tool_input":{"command":"echo push","command:x":1}}'
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"command":"git ship","command:x":1}}'
grep -q 'reaches main' "$tmp/err" || fail "the key with a colon was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"'"$onmain"'","cwd:x":1,"tool_input":{"command":"git push"}}'
grep -q 'pushes main' "$tmp/err" || fail "the cwd with a colon was refused for another reason: $(cat "$tmp/err")"
# The last of a repeated key counts for all three, and a value that is no string clears it.
raw 2 '{"tool_input":{"command":"echo push","command":null}}'
raw 2 '{"tool_input":{"command":"echo push"},"tool_input":"x"}'
raw 2 '{"cwd":"'"$onfeat"'","cwd":"'"$onmain"'","tool_input":{"command":"git push"}}'
grep -q 'pushes main' "$tmp/err" || fail "the repeated cwd was refused for another reason: $(cat "$tmp/err")"
raw 0 '{"cwd":"'"$onfeat"'","tool_name":"Bash","tool_name":"PowerShell","tool_input":{"command":"echo `git tag v2`"}}'
# A \u escape in a key can spell tool_input, and in a value a guarded word.
raw 2 '{"tool\u005finput":{"command":"git \u0070ush origin main"}}'
raw 2 '{"tool_input":{"command":"ls"},"tool_\u0069nput":{"command":"git ship"}}'
raw 2 '{"tool\u005finput":{"command":"ls"}}'
# A \u escape the hook would read as a space is part of a word to the shell, so a # after it is no
# comment, and escapes can spell a guarded word: any escape but & < > ' is refused.
refused 'echo\u001f#; git push origin main'
refused 'echo\u0001#; git push origin main'
refused 'echo\u007f#; git push origin main'
refused 'echo\u263a#; git push origin main'
refused 'echo\ud83d\ude00#; git push origin main'
refused 'git \u0070ush origin main'
refused 'echo\u001f#; ls'
allowed 'ls \u0026\u0026 echo \u0027a\u0027 \u003e out \u003C in'
# A lone carriage return ends a line in PowerShell, so a # after it starts a comment there.
refused 'git push origin main\r# comment' . PowerShell
allowed 'git status\r\ngit log' . PowerShell
# The cwd is decoded too: an escape the hook cannot decode faithfully there is refused, an escaped
# backslash (a Windows path) is not, and neither is a literal backslash and u in the command.
raw 2 '{"cwd":"/tmp/a\u0001b","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"/tmp/a\nb","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
raw 0 '{"cwd":"C:\\new\\x","tool_input":{"command":"git status"}}'
allowed 'echo \\u263a; git status'
# Bash keeps a CR inside a word, so for Bash any CR is refused; a backspace or form feed is
# refused for both shells.
refused 'echo\r#; git push origin main'
refused 'git push origin \\\r\nmain'
refused 'echo\b#; git push origin main' . PowerShell
refused 'echo\f#; git push origin main'
# A cwd with any escape but a quote or a slash is refused: a tab there is no space.
raw 2 '{"cwd":"/tmp/a\tb","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"/tmp/a\fb","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
# A raw separator byte would turn into a backslash when the hook decodes escapes.
us=$(printf '\037')
raw 2 "{\"tool_input\":{\"command\":\"echo a$us; git push origin main \\u0026\"}}"
# A failure of the hook itself fails closed for a command that mentions a push: here git kills it.
mkdir "$tmp/shim" && printf '#!/bin/sh\nkill -TERM "$PPID"\n' > "$tmp/shim/git" &&
  chmod +x "$tmp/shim/git" || fail "setting up the git shim failed"
n=$((n + 1))
printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"git push origin my-branch"}}' "$onfeat" |
  PATH="$tmp/shim:$PATH" sh "$hook" 2>"$tmp/err"
# The shell may add its own line for the signal, so only the exit and the reason are checked.
[ $? -eq 2 ] && grep -q 'the hook failed' "$tmp/err" ||
  fail "git push under a git that kills the hook: not refused as a failure: $(cat "$tmp/err")"
# The same when only a line join makes the command a push: the raw text mentions none.
n=$((n + 1))
printf '%s' '{"cwd":"'"$onfeat"'","tool_name":"Bash","tool_input":{"command":"gi\\\nt pu\\\nsh origin my-branch"}}' |
  PATH="$tmp/shim:$PATH" sh "$hook" 2>"$tmp/err"
[ $? -eq 2 ] && grep -q 'the hook failed' "$tmp/err" ||
  fail "a joined git push under a git that kills the hook: not refused as a failure: $(cat "$tmp/err")"
# A Windows cwd, backslashes JSON-escaped, as Claude Code sends it on Windows.
if command -v cygpath >/dev/null 2>&1; then
  winmain=$(cygpath -w "$onmain" | sed 's/\\/\\\\/g')
  refused 'git push' "$winmain"
  winfeat=$(cygpath -w "$onfeat" | sed 's/\\/\\\\/g')
  allowed 'git push' "$winfeat"
  winspaced=$(cygpath -m "$spaced")
  allowed "cd \\\"$winspaced\\\" && git push origin feat"
fi

# settings.json runs the hook before every Bash and PowerShell call.
settings="$(dirname "$hook")/../settings.json"
tr -d ' \t\r\n' < "$settings" |
  grep -qF '"PreToolUse":[{"matcher":"Bash|PowerShell","hooks":[{"type":"command","command":"sh\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/push-guard.sh"' ||
  fail "settings.json does not run push-guard.sh before Bash and PowerShell calls"

echo "push-guard.test: ok ($n cases)"
