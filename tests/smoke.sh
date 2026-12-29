#!/usr/bin/env bash
set -euo pipefail

# 키트 자체 검사: 문법, 부록 D 일치, 임시 저장소에 두 번 설치(네트워크·GitHub·Orca 없이)
#   bash tests/smoke.sh

KIT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }

for f in "$KIT"/install.sh "$KIT"/files/scripts/*.sh "$KIT"/docs/build-pdf.sh; do
  bash -n "$f" || fail "문법 오류 $f"
done
echo "ok  bash -n"
# bash 3.2(macOS 기본 /bin/bash)는 $( ) 안 case 의 여는 괄호 없는 패턴 `x)` 를 치환의 끝으로 읽는다 — bash -n 은 통과하고 그 줄을 실행할 때에야
# 깨진다(#65). 한 줄 안에서 $( 뒤에 오는 case 는 패턴을 `(x)` 로 쓰거나 치환 밖으로 뺀다. 닫힌 치환 뒤의 case 를 잡지 않으려고 $( 와 case 사이에 ) 가 없는 줄만
# 본다 — 여러 줄에 걸친 치환과, 안쪽 치환이 닫힌 뒤에 오는 case(`$(a "$(b)"; case …)`)는 보지 못한다
case_in_subst() { grep -nE '\$\(([^)]*[;&|({[:space:]])?case[[:space:]]+.+[[:space:]]+in[[:space:]]+[^([:space:]]' "$@" | grep -vE '^([^:]*:)?[0-9]+:[[:space:]]*#' || true; }
[[ "$(printf '%s\n' 'x="a$(case "$v" in 1) ;; *) echo b ;; esac)"' $'x="$(\tcase "$v" in\t1) ;; esac)"' 'x="$([[ $v -eq 1 ]] && echo "a$(case "$v" in 1) ;; esac)")"' | case_in_subst | wc -l)" -eq 3 \
   && -z "$(printf '%s\n' 'x="a$(case "$v" in (1) ;; (*) echo b ;; esac)"' 'case "$v" in 1) y="$(echo b)" ;; esac' 'x="$(echo b)"; case "$x" in 1) ;; esac' \
              'echo "$(date)" # in case you are in doubt' '# $(case "$v" in 1) ;; esac)' | case_in_subst)" ]] \
  || fail "case_in_subst 가 치환 안의 괄호 없는 case 패턴만 잡지 않는다"
bad="$(case_in_subst "$KIT"/install.sh "$KIT"/files/scripts/*.sh "$KIT"/docs/build-pdf.sh)"
[[ -z "$bad" ]] || fail "\$( ) 안 case 에 여는 괄호 없는 패턴 — bash 3.2 에서 구문 오류다(패턴을 (x) 로 쓰거나 치환 밖으로): $bad"
echo "ok  \$( ) 안 case 패턴(bash 3.2, #65)"
node --check "$KIT/bin/ticket-loop-kit.js" || fail "bin/ticket-loop-kit.js 문법 오류"
[[ "$(jq -r .version "$KIT/package.json")" == "$(cat "$KIT/VERSION")" ]] || fail "package.json version 과 VERSION 이 다르다"
[[ "$(node "$KIT/bin/ticket-loop-kit.js" --version)" == "$(cat "$KIT/VERSION")" ]] || fail "--version 이 VERSION 과 다르다"
echo "ok  npx 껍질 문법·버전"

python3 - "$KIT" <<'EOF' || fail "docs/guide.html 부록 D가 files/scripts/ticket-loop.sh와 다르다"
import html, re, sys
kit = sys.argv[1]
h = open(f"{kit}/docs/guide.html", encoding="utf-8").read()
m = re.search(r'<h3>D\..*?<pre class="script"><code>(.*?)</code></pre>', h, re.S)
s = open(f"{kit}/files/scripts/ticket-loop.sh", encoding="utf-8").read().rstrip("\n")
sys.exit(0 if m and html.unescape(m.group(1)) == s else 1)
EOF
echo "ok  부록 D 일치"

T="$(mktemp -d "${TMPDIR:-/tmp}/ticket-loop-kit-smoke.XXXXXX")"
trap 'rm -rf "$T"' EXIT
git -C "$T" init -q -b main
git -C "$T" commit -q --allow-empty -m init
run() { (cd "$T" && KIT_DIR="$KIT" bash "$KIT/install.sh" --no-skills --no-github --no-git-credential --no-orca >/dev/null); }

run
for f in scripts/ticket-loop.sh scripts/ticket-state.sh scripts/sync-mattpocock-skills.sh \
         .claude/skills/setup-ticket-loop/SKILL.md .claude/skills/implement/SKILL.md .claude/skills/pr/SKILL.md \
         .ticket-loop/worker-rules.md .ticket-loop/kit.json docs/loop-reports/README.md docs/agents/issue-tracker.md; do
  [[ -f "$T/$f" ]] || fail "설치 뒤 $f 없음"
done
[[ -x "$T/scripts/ticket-loop.sh" ]] || fail "ticket-loop.sh 실행 권한 없음"
# 0.7 배치: 정본은 .agents/skills/<이름>(Codex), .claude/skills/<이름>은 그 링크(Claude Code). Codex 메타데이터와 명령 규칙도 놓인다
for sk in setup-ticket-loop loop-triage implement pr; do
  [[ -d "$T/.agents/skills/$sk" && ! -L "$T/.agents/skills/$sk" ]] || fail ".agents/skills/$sk 가 실제 디렉터리가 아님"
  [[ -L "$T/.claude/skills/$sk" && "$(readlink "$T/.claude/skills/$sk")" == "../../.agents/skills/$sk" ]] || fail ".claude/skills/$sk 가 ../../.agents/skills/$sk 링크가 아님"
  [[ -f "$T/.agents/skills/$sk/agents/openai.yaml" ]] || fail ".agents/skills/$sk/agents/openai.yaml 없음"
done
grep -q 'allow_implicit_invocation: false' "$T/.agents/skills/implement/agents/openai.yaml" || fail "implement 의 openai.yaml 에 allow_implicit_invocation: false 없음"
[[ -f "$T/.codex/rules/ticket-loop.rules" ]] && grep -q '"git", "push", "origin", "main"' "$T/.codex/rules/ticket-loop.rules" && ! grep -q '__BASE__' "$T/.codex/rules/ticket-loop.rules" || fail ".codex/rules/ticket-loop.rules 가 없거나 __BASE__ 가 안 채워짐"
grep -q 'Call the Skill tool' "$KIT/templates/.agents/skills/implement/SKILL.md" && fail "implement 템플릿에 Claude 전용 문구(Call the Skill tool)가 남음"
jq -e '.permissions.deny | index("Bash(gh pr merge:*)")' "$T/.claude/settings.json" >/dev/null || fail "deny 병합 안 됨"
grep -qxF '/.ticket-loop/*.log' "$T/.gitignore" || fail ".gitignore 줄 없음"
grep -qxF '/.ticket-loop/*.jsonl' "$T/.gitignore" || fail ".gitignore jsonl 줄 없음"
grep -qxF '/.ticket-loop/stops/' "$T/.gitignore" || fail ".gitignore 에 멈춤 기록(/.ticket-loop/stops/) 줄 없음"
grep -q 'allow_implicit_invocation: false' "$T/.agents/skills/loop-triage/agents/openai.yaml" && grep -q '^disable-model-invocation: true$' "$T/.agents/skills/loop-triage/SKILL.md" \
  || fail "loop-triage 스킬이 명시 호출 전용이 아님"
jq -e '.managed | index(".agents/skills/loop-triage/SKILL.md")' "$T/.ticket-loop/kit.json" >/dev/null || fail "kit.json managed 에 loop-triage 스킬이 없음"
echo "ok  첫 설치"

# #5: 설치본에서 `__[A-Z_]*__`에 걸리는 줄은 사용자가 채울 자리표뿐이어야 한다. setup-ticket-loop 스킬의 자리표 표에 적힌 이름을
# 모두 임의 값으로 채운 뒤 그 스킬 5절의 검사를 그대로 돌려 결과가 비어야 한다(주석 속 __PLACEHOLDERS__ 같은 낱말이 들어오면 여기서 걸린다)
F="$T/filled"; rm -rf "$F"; mkdir -p "$F/.agents/skills"
cp -R "$T/.agents/skills/implement" "$T/.agents/skills/pr" "$F/.agents/skills/"; cp -R "$T/.ticket-loop" "$T/.codex" "$F/"
names="$(grep -o '^| `__[A-Z_]*__` |' "$KIT/files/.agents/skills/setup-ticket-loop/SKILL.md" | grep -o '__[A-Z_]*__')"
[[ "$(wc -l <<<"$names")" -ge 8 ]] || fail "setup-ticket-loop 스킬의 자리표 표를 읽지 못함: $names"
while IFS= read -r n; do find "$F" -type f -exec sed -i.bak "s/$n/filled/g" {} +; done <<<"$names"
find "$F" -name '*.bak' -delete
left="$(cd "$F" && grep -rn '__[A-Z_]*__' .agents/skills/implement .agents/skills/pr .ticket-loop .codex || true)"
[[ -z "$left" ]] || fail "자리표를 다 채워도 5절 검사에 남는 줄: $left"
echo "ok  자리표를 채운 설치본에서 setup-ticket-loop 5절 검사가 빈다"

# 프로젝트 소유 파일은 두 번째 설치에서 유지돼야 한다
echo "project edit" >> "$T/.ticket-loop/worker-rules.md"
echo "tracker edit" >> "$T/docs/agents/issue-tracker.md"
echo "# rules edit" >> "$T/.codex/rules/ticket-loop.rules"
jq '.permissions.deny += ["Bash(rm -rf:*)"]' "$T/.claude/settings.json" > "$T/s.json" && mv "$T/s.json" "$T/.claude/settings.json"
cp "$T/.claude/settings.json" "$T/before.json"; cp "$T/.gitignore" "$T/before.gitignore"
run
grep -q "project edit" "$T/.ticket-loop/worker-rules.md" || fail "재설치가 프로젝트 소유 파일을 덮어씀"
grep -q "tracker edit" "$T/docs/agents/issue-tracker.md" || fail "재설치가 docs/agents/issue-tracker.md 를 덮어씀"
grep -q "rules edit" "$T/.codex/rules/ticket-loop.rules" || fail "재설치가 .codex/rules 를 덮어씀"
[[ -L "$T/.claude/skills/implement" ]] || fail "재설치 뒤 .claude/skills/implement 링크가 사라짐"
cmp -s "$T/before.json" "$T/.claude/settings.json" || fail "재설치가 settings.json을 바꿈"
cmp -s "$T/before.gitignore" "$T/.gitignore" || fail "재설치가 .gitignore에 줄을 또 넣음"
echo "ok  재설치 멱등"

# 0.6 이하가 설치한 저장소: .claude/skills/<이름> 실제 디렉터리(관리 setup-ticket-loop, 프로젝트 소유 implement·pr) → .agents/skills/ + 링크.
# 프로젝트 소유는 git mv 로 이력을 잇고 내용을 유지한다. 관리 스킬은 새 내용으로 덮인다
L6="$T/layout06"; mkdir -p "$L6/.claude/skills/setup-ticket-loop" "$L6/.claude/skills/implement"; git -C "$L6" init -q -b main
echo old-managed > "$L6/.claude/skills/setup-ticket-loop/SKILL.md"; echo my-implement > "$L6/.claude/skills/implement/SKILL.md"
git -C "$L6" add -A >/dev/null; git -C "$L6" -c user.name=t -c user.email=t@t commit -q -m "0.6 layout"
out="$(cd "$L6" && KIT_DIR="$KIT" bash "$KIT/install.sh" --no-skills --no-github --no-git-credential --no-orca 2>&1)" || fail "0.6 배치 설치 실패: $out"
grep -q 'Moved setup-ticket-loop implement from .claude/skills/' <<<"$out" || fail "배치 이동 안내가 없음: $out"
[[ "$(cat "$L6/.agents/skills/implement/SKILL.md")" == my-implement && -L "$L6/.claude/skills/implement" ]] || fail "프로젝트 소유 implement 가 .agents/skills 로 옮겨지지 않았거나 내용이 바뀜"
grep -q 'ticket-loop-kit 관리 파일' "$L6/.agents/skills/setup-ticket-loop/SKILL.md" && [[ -L "$L6/.claude/skills/setup-ticket-loop" ]] || fail "관리 스킬이 옮겨진 뒤 새 내용으로 덮이지 않음"
[[ -L "$L6/.claude/skills/pr" && -f "$L6/.agents/skills/pr/SKILL.md" ]] || fail "새 템플릿 pr 이 .agents/skills 에 놓이고 링크되지 않음"
git -C "$L6" status --porcelain | grep -q '^R  .claude/skills/implement/SKILL.md -> .agents/skills/implement/SKILL.md' || fail "0.6 배치: implement 를 git mv 로 옮기지 않음(이력 끊김)"
echo "ok  0.6 → .agents/skills 배치 마이그레이션(설치기)"

# 0.2 이하가 설치한 저장소(.orca-loop/, setup-orca-loop, 옛 .gitignore 줄)를 옮긴다. 프로젝트 소유 편집과 로그는 따라간다
M="$T/migrate"; mkdir -p "$M/.orca-loop" "$M/.claude/skills/setup-orca-loop"; git -C "$M" init -q -b main
printf 'old rules\n' > "$M/.orca-loop/worker-rules.md"; printf 'CI_SKIP_REGEX="${CI_SKIP_REGEX:-^docs/}"\n' > "$M/.orca-loop/loop.env"
printf 'log line\n' > "$M/.orca-loop/loop-1012.log"; echo old > "$M/.claude/skills/setup-orca-loop/SKILL.md"
printf '/.orca-loop/*.log\n/.orca-loop/*.jsonl\n' > "$M/.gitignore"
git -C "$M" add -A >/dev/null; git -C "$M" -c user.name=t -c user.email=t@t commit -q -m old
(cd "$M" && KIT_DIR="$KIT" bash "$KIT/install.sh" --no-skills --no-github --no-git-credential --no-orca >/dev/null 2>&1) || fail "마이그레이션 설치 실패"
[[ ! -e "$M/.orca-loop" && -d "$M/.ticket-loop" ]] || fail ".orca-loop → .ticket-loop 이동 안 됨"
grep -q 'old rules' "$M/.ticket-loop/worker-rules.md" || fail "마이그레이션이 프로젝트 소유 worker-rules.md 를 잃음"
grep -q 'CI_SKIP_REGEX' "$M/.ticket-loop/loop.env" || fail "마이그레이션이 loop.env 를 잃음"
[[ -f "$M/.ticket-loop/loop-1012.log" ]] || fail "마이그레이션이 로그를 잃음"
[[ ! -e "$M/.claude/skills/setup-orca-loop" && -f "$M/.claude/skills/setup-ticket-loop/SKILL.md" ]] || fail "옛 스킬이 남았거나 새 스킬이 없음"
grep -q '^/\.orca-loop/' "$M/.gitignore" && fail ".gitignore 에 옛 줄이 남음"
grep -qxF '/.ticket-loop/*.log' "$M/.gitignore" || fail ".gitignore 에 새 줄이 없음"
git -C "$M" status --porcelain | grep -q '^R  .orca-loop/worker-rules.md -> .ticket-loop/worker-rules.md' || fail "git mv 로 옮기지 않음(이력 끊김)"
echo "ok  0.2 → .ticket-loop 마이그레이션"

# 0.3 이 설치한 저장소(.agent-loop/, setup-agent-loop, 옛 .gitignore 줄)도 같은 길로 옮긴다
M3="$T/migrate3"; mkdir -p "$M3/.agent-loop" "$M3/.claude/skills/setup-agent-loop"; git -C "$M3" init -q -b main
printf 'old rules\n' > "$M3/.agent-loop/worker-rules.md"; printf 'BACKEND="${BACKEND:-cmux}"\n' > "$M3/.agent-loop/loop.env"
printf '{"issue":1}\n' > "$M3/.agent-loop/tickets.jsonl"; echo old > "$M3/.claude/skills/setup-agent-loop/SKILL.md"
printf '# 티켓 루프 로그 — 규칙·설정 파일만 커밋한다\n/.agent-loop/*.log\n# 티켓 루프의 티켓별 기록(RECORDS_FILE) — 기계별 원자료. 스펙 리포트(docs/loop-reports/)만 커밋한다\n/.agent-loop/*.jsonl\nkeep-me\n' > "$M3/.gitignore"   # 0.3 설치기가 쓴 주석 + 사용자 줄
mkdir -p "$M3/docs/agents"; printf '설정은 .agent-loop/loop.env 에 있다\n' > "$M3/docs/agents/ticket-loop.md"   # 옛 경로를 가리키는 프로젝트 문서
git -C "$M3" add -A >/dev/null; git -C "$M3" -c user.name=t -c user.email=t@t commit -q -m old
out="$(cd "$M3" && KIT_DIR="$KIT" bash "$KIT/install.sh" --no-skills --no-github --no-git-credential --no-orca 2>&1)" || fail "0.3 마이그레이션 설치 실패"
grep -q 'old paths' <<<"$out" && grep -q 'docs/agents/ticket-loop.md' <<<"$out" || fail "옛 경로를 가리키는 docs/agents/ticket-loop.md 경고가 없음"
[[ ! -e "$M3/.agent-loop" && -d "$M3/.ticket-loop" ]] || fail ".agent-loop → .ticket-loop 이동 안 됨"
grep -q 'old rules' "$M3/.ticket-loop/worker-rules.md" || fail "0.3 마이그레이션이 worker-rules.md 를 잃음"
grep -qxF 'BACKEND="${BACKEND:-cmux}"' "$M3/.ticket-loop/loop.env" || fail "0.3 마이그레이션이 loop.env 를 잃음"
[[ -f "$M3/.ticket-loop/tickets.jsonl" ]] || fail "0.3 마이그레이션이 기록을 잃음"
[[ ! -e "$M3/.claude/skills/setup-agent-loop" && -f "$M3/.claude/skills/setup-ticket-loop/SKILL.md" ]] || fail "옛 setup-agent-loop 가 남았거나 새 스킬이 없음"
grep -q '^/\.agent-loop/' "$M3/.gitignore" && fail ".gitignore 에 /.agent-loop/ 줄이 남음"
grep -qxF '/.ticket-loop/*.jsonl' "$M3/.gitignore" || fail ".gitignore 에 새 jsonl 줄이 없음"
[[ "$(grep -cxF '# 티켓 루프 로그 — 규칙·설정 파일만 커밋한다' "$M3/.gitignore")" == 1 ]] || fail ".gitignore 에 키트 주석이 고아로 남았거나 없음(0.7.0 회귀)"
grep -qxF 'keep-me' "$M3/.gitignore" || fail ".gitignore 의 사용자 줄을 지움"
awk 'prev == "" && $0 == "" { bad = 1 } { prev = $0 } END { exit bad }' "$M3/.gitignore" || fail ".gitignore 에 빈 줄이 연달아 남음"
git -C "$M3" status --porcelain | grep -q '^D  .claude/skills/setup-agent-loop/SKILL.md' || fail "옛 setup-agent-loop 삭제가 git rm 으로 스테이징되지 않음"
git -C "$M3" status --porcelain | grep -q '^R  .agent-loop/worker-rules.md -> .ticket-loop/worker-rules.md' || fail "0.3: git mv 로 옮기지 않음(이력 끊김)"
# 둘 다 있고 새 경로는 없으면 첫 번째(.agent-loop)만 옮기고 .orca-loop 는 경고와 함께 남긴다
M4="$T/migrate4"; mkdir -p "$M4/.agent-loop" "$M4/.orca-loop"; git -C "$M4" init -q -b main; git -C "$M4" commit -q --allow-empty -m init
echo new > "$M4/.agent-loop/loop.env"; echo older > "$M4/.orca-loop/loop.env"
out="$(cd "$M4" && KIT_DIR="$KIT" bash "$KIT/install.sh" --no-skills --no-github --no-git-credential --no-orca 2>&1)" || fail "두 옛 경로 마이그레이션 설치 실패"
[[ "$(cat "$M4/.ticket-loop/loop.env")" == new && -d "$M4/.orca-loop" ]] || fail ".agent-loop 가 아니라 .orca-loop 를 옮겼거나 .orca-loop 를 지움"
grep -q 'Both .orca-loop/ and .ticket-loop/ exist' <<<"$out" || fail "남은 .orca-loop 에 경고가 없음"
echo "ok  0.3 → .ticket-loop 마이그레이션 · 두 옛 경로"

# 스킬 동기화: 가짜 upstream(plugin.json + 스킬 디렉터리)으로 네트워크 없이 — 묶음 선택, 이름 바꾸기, 본문 치환, 지난 설치 스킬 유지(kept)·--prune
U="$T/upstream"; mkdir -p "$U/.claude-plugin" "$U/.changeset"; git -C "$U" init -q -b main
ALL=(tdd code-review grill-with-docs to-spec to-tickets retro grilling domain-modeling writing-for-agents implement pr ask-matt wizard)
for sk in "${ALL[@]}"; do
  mkdir -p "$U/skills/engineering/$sk/agents"
  printf -- '---\nname: %s\ndescription: x\n---\nUses the `code-review` skill. If missing, run `/setup-matt-pocock-skills`. See /code-review and "code-review".\n' "$sk" > "$U/skills/engineering/$sk/SKILL.md"
  echo ref > "$U/skills/engineering/$sk/agents/openai.yaml"
done
printf '{"name":"mattpocock-skills","version":"9.9.9","skills":[%s]}\n' "$(printf '"./skills/engineering/%s",' "${ALL[@]}" | sed 's/,$//')" > "$U/.claude-plugin/plugin.json"
echo readme > "$U/.changeset/README.md"; echo cs > "$U/.changeset/one.md"
git -C "$U" add -A >/dev/null; git -C "$U" -c user.name=t -c user.email=t@t commit -q -m up
W="$T/sync"; mkdir -p "$W/.claude/skills/implement"; git -C "$W" init -q -b main; echo mine > "$W/.claude/skills/implement/SKILL.md"
SYNC="$KIT/files/scripts/sync-mattpocock-skills.sh"
sync_run() { (cd "$W" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" bash "$SYNC" "$@" 2>&1); }
mkdir -p "$T/emptyhome/.claude"
out="$(sync_run --no-workflow)" || fail "동기화(core) 실패: $out"   # 새 설치의 플래그 없는 기본값(플러그인 없으면 workflow 도)은 아래 #26 블록에서 본다
[[ -f "$W/.claude/skills/tdd/SKILL.md" && -f "$W/.claude/skills/ticket-review/SKILL.md" && -f "$W/.claude/skills/ticket-review/agents/openai.yaml" ]] || fail "core 스킬이 없음"
[[ -d "$W/.agents/skills/tdd" && ! -L "$W/.agents/skills/tdd" && -L "$W/.claude/skills/tdd" && "$(readlink "$W/.claude/skills/tdd")" == "../../.agents/skills/tdd" ]] || fail "정본이 .agents/skills 가 아니거나 .claude/skills/tdd 가 링크가 아님"
[[ ! -e "$W/.claude/skills/.mattpocock.json" ]] || fail "매니페스트가 옛 자리(.claude/skills)에 생김"
for sk in code-review grill-with-docs to-tickets ask-matt wizard pr; do [[ ! -e "$W/.claude/skills/$sk" ]] || fail "들이지 않을 스킬 $sk 가 놓임"; done
[[ "$(cat "$W/.claude/skills/implement/SKILL.md")" == mine ]] || fail "프로젝트 소유 implement 가 바뀜"
grep -q '^name: ticket-review$' "$W/.claude/skills/ticket-review/SKILL.md" || fail "code-review → ticket-review 이름 변경 안 됨"
grep -q '`ticket-review` skill' "$W/.claude/skills/tdd/SKILL.md" && grep -q '/ticket-review and "ticket-review"' "$W/.claude/skills/tdd/SKILL.md" || fail "본문의 code-review 참조가 안 바뀜"
grep -q '/setup-ticket-loop' "$W/.claude/skills/tdd/SKILL.md" && ! grep -q 'setup-matt-pocock' "$W/.claude/skills/tdd/SKILL.md" || fail "/setup-matt-pocock-skills 안내가 안 바뀜"
M="$W/.agents/skills/.mattpocock.json"
[[ "$(jq -c '.skills' "$M")" == '["tdd","ticket-review"]' && "$(jq -r .workflow "$M")" == false && "$(jq -r .pending_changesets "$M")" == 1 && "$(jq -r .version "$M")" == 9.9.9 ]] || fail "매니페스트(core) 내용이 다름: $(cat "$M")"
grep -q '2 skills synced (core)' <<<"$out" || fail "요약 줄 없음: $out"
out="$(sync_run --workflow)" || fail "동기화(--workflow) 실패: $out"
[[ "$(jq -r '.skills | length' "$M")" == 9 && "$(jq -r .workflow "$M")" == true ]] || fail "workflow 묶음이 9개가 아님"
[[ -f "$W/.claude/skills/grilling/SKILL.md" && -f "$W/.claude/skills/writing-for-agents/SKILL.md" ]] || fail "workflow 의존 스킬이 없음"
sync_run >/dev/null || fail "동기화(auto) 실패"
[[ "$(jq -r '.skills | length' "$M")" == 9 ]] || fail "플래그 없이 다시 돌리면 지난 선택(workflow)을 유지해야 한다"
out="$(sync_run --no-workflow)" || fail "동기화(--no-workflow) 실패: $out"
[[ "$(jq -c '.skills' "$M")" == '["tdd","ticket-review"]' && ! -e "$W/.claude/skills/to-tickets" && ! -e "$W/.agents/skills/to-tickets" ]] || fail "--no-workflow 가 workflow 묶음(정본·링크)을 지우지 않음"
grep -q 'removed to-tickets' <<<"$out" || fail "제거 로그 없음"
# 0.5 이하가 들인 매니페스트(workflow 키 없음; 두 묶음 밖의 wizard·ask-matt, upstream 에서 사라진 gone, setup-matt-pocock-skills, 손으로 지운 handoff)
# → to-tickets 가 있었으니 workflow 켜짐. wizard·ask-matt 는 kept 로 유지·동기화, gone 은 그대로, setup-matt-pocock-skills 는 지움, handoff 는 다시 들이지 않음
for sk in wizard ask-matt gone setup-matt-pocock-skills; do mkdir -p "$W/.claude/skills/$sk"; echo old > "$W/.claude/skills/$sk/SKILL.md"; done
jq '.skills = ["tdd","ticket-review","wizard","ask-matt","gone","handoff","setup-matt-pocock-skills","to-tickets","grilling"] | del(.workflow)' "$M" > "$M.tmp" && mv "$M.tmp" "$M"
rc=0; out="$(sync_run --check)" || rc=$?
[[ $rc -eq 0 ]] && grep -q '3 skills from an earlier install are outside the selected sets (ask-matt gone wizard)' <<<"$out" && grep -q 'setup-matt-pocock-skills will be removed' <<<"$out" \
  || fail "--check 가 kept 를 알리지 않음(rc=$rc): $out"
out="$(sync_run)" || fail "0.5 매니페스트에서 동기화 실패: $out"
[[ -f "$W/.claude/skills/to-tickets/SKILL.md" && "$(jq -r .workflow "$M")" == true ]] || fail "0.5 매니페스트에서 workflow 가 유지되지 않음"
[[ -f "$W/.claude/skills/wizard/SKILL.md" && "$(cat "$W/.claude/skills/wizard/SKILL.md")" != old && -L "$W/.claude/skills/wizard" ]] || fail "kept 스킬 wizard 가 유지·동기화·링크되지 않음"
grep -q 'moved   3 skills from .claude/skills/ to .agents/skills/ (ask-matt gone wizard' <<<"$out" || fail "옛 자리의 kept 스킬을 옮긴 안내가 없음: $out"
[[ -d "$W/.agents/skills/gone" && -L "$W/.claude/skills/gone" ]] || fail "upstream 에 없는 kept 스킬 gone 이 .agents/skills 로 옮겨지지 않음"
grep -q '`ticket-review` skill' "$W/.claude/skills/ask-matt/SKILL.md" || fail "kept 스킬 본문 치환 안 됨"
[[ "$(cat "$W/.claude/skills/gone/SKILL.md")" == old ]] || fail "upstream 에 없는 kept 스킬 gone 이 바뀌었거나 지워짐"
[[ ! -e "$W/.claude/skills/setup-matt-pocock-skills" && ! -e "$W/.claude/skills/handoff" ]] || fail "setup-matt-pocock-skills 가 남았거나 handoff 가 다시 들어옴"
[[ "$(jq -c '.kept' "$M")" == '["ask-matt","gone","wizard"]' && "$(jq -r '.skills | length' "$M")" == 12 ]] || fail "매니페스트 kept 가 다름: $(jq -c '{kept, skills}' "$M")"
grep -q 'kept 3 from an earlier install' <<<"$out" && grep -q 'kept    gone (no longer in upstream' <<<"$out" && grep -q 'removed setup-matt-pocock-skills (superseded' <<<"$out" || fail "kept 로그 없음: $out"
sync_run >/dev/null || fail "kept 상태에서 재동기화 실패"
[[ "$(jq -c '.kept' "$M")" == '["ask-matt","gone","wizard"]' ]] || fail "재동기화가 kept 를 잃음"
out="$(sync_run --prune)" || fail "--prune 실패: $out"
for sk in wizard ask-matt gone; do [[ ! -e "$W/.claude/skills/$sk" && ! -e "$W/.agents/skills/$sk" && ! -L "$W/.claude/skills/$sk" ]] || fail "--prune 뒤에도 $sk 가 남음"; done
[[ "$(jq -c '.kept' "$M")" == '[]' && "$(jq -r '.skills | length' "$M")" == 9 ]] || fail "--prune 뒤 매니페스트가 다름: $(jq -c '{kept, skills}' "$M")"
grep -q 'removed wizard (--prune)' <<<"$out" || fail "--prune 제거 로그 없음"
echo "ok  스킬 동기화(가짜 upstream)"

# #20: 매니페스트 project_owned 에 적은 스킬(이름을 바꿔 들인 ticket-review 포함)은 덮어쓰지 않고 요약의 project-owned 목록에 나온다.
# 그 밖의 스킬에 로컬 수정이 있으면 전처럼 덮어쓰되 요약에 `overwrote local edits: <이름>` 을 낸다 — 지난 동기화의 upstream 커밋 사본과 비교하므로
# 커밋된 수정도 잡고, upstream 만 바뀐 스킬(tdd)은 잡지 않는다
jq '.project_owned += ["ticket-review"]' "$M" > "$M.tmp" && mv "$M.tmp" "$M"
echo 'local spec brief' >> "$W/.agents/skills/ticket-review/SKILL.md"
echo 'local tweak' >> "$W/.agents/skills/grilling/SKILL.md"
git -C "$W" add -A >/dev/null; git -C "$W" -c user.name=t -c user.email=t@t commit -q -m "local edits"
printf -- '---\nname: tdd\ndescription: x\n---\nnew upstream body. Uses the `code-review` skill.\n' > "$U/skills/engineering/tdd/SKILL.md"
git -C "$U" add -A >/dev/null; git -C "$U" -c user.name=t -c user.email=t@t commit -q -m up2
rc=0; out="$(sync_run --check)" || rc=$?
[[ $rc -eq 0 ]] && ! grep -q 'ticket-review' <<<"$out" || fail "--check 가 project_owned 인 ticket-review 를 알림(rc=$rc): $out"
out="$(sync_run)" || fail "project_owned 동기화 실패: $out"
grep -q 'local spec brief' "$W/.agents/skills/ticket-review/SKILL.md" || fail "매니페스트 project_owned 의 ticket-review 가 덮어써짐"
[[ -L "$W/.claude/skills/ticket-review" ]] || fail "project_owned 인 ticket-review 의 링크가 사라짐"
grep -q 'new upstream body' "$W/.agents/skills/tdd/SKILL.md" && grep -q '`ticket-review` skill' "$W/.agents/skills/tdd/SKILL.md" || fail "project_owned 가 아닌 tdd 가 upstream 으로 갱신(치환 포함)되지 않음"
! grep -q 'local tweak' "$W/.agents/skills/grilling/SKILL.md" || fail "project_owned 가 아닌 grilling 의 로컬 수정이 덮어써지지 않음"
grep -q 'project-owned (update by hand): implement pr ticket-review' <<<"$out" || fail "요약의 project-owned 목록에 ticket-review 가 없음: $out"
grep -q 'overwrote local edits: grilling' <<<"$out" || fail "덮어쓴 로컬 수정 안내가 없음: $out"
! grep -q 'overwrote local edits:.*tdd' <<<"$out" || fail "upstream 만 바뀐 tdd 를 로컬 수정으로 봄: $out"
grep -q '8 skills synced (core + workflow)' <<<"$out" || fail "project_owned 를 뺀 수가 아님: $out"
[[ "$(jq -c '.project_owned' "$M")" == '["implement","pr","ticket-review"]' ]] || fail "매니페스트가 project_owned 를 잃음: $(jq -c .project_owned "$M")"
[[ "$(jq -c '.skills' "$M")" == '["domain-modeling","grill-with-docs","grilling","retro","tdd","to-spec","to-tickets","writing-for-agents"]' ]] || fail "매니페스트 skills 에 project_owned 가 남음: $(jq -c .skills "$M")"
out="$(sync_run)" || fail "project_owned 재동기화 실패: $out"
! grep -q 'overwrote local edits' <<<"$out" || fail "로컬 수정이 없는데 덮어쓴 안내가 남: $out"
grep -q 'local spec brief' "$W/.agents/skills/ticket-review/SKILL.md" || fail "재동기화가 project_owned 의 ticket-review 를 덮어씀"
# project_owned 에서 빼면 다시 들이되, 지난 매니페스트 skills 에 없던 디렉터리라도 upstream 사본과 달랐으면 알린다
jq '.project_owned -= ["ticket-review"]' "$M" > "$M.tmp" && mv "$M.tmp" "$M"
out="$(sync_run)" || fail "project_owned 해제 뒤 동기화 실패: $out"
! grep -q 'local spec brief' "$W/.agents/skills/ticket-review/SKILL.md" || fail "project_owned 에서 뺀 ticket-review 가 다시 들여지지 않음"
grep -q 'overwrote local edits: ticket-review' <<<"$out" || fail "project_owned 에서 뺀 ticket-review 를 덮어쓴 안내가 없음: $out"
[[ "$(jq -c '.project_owned' "$M")" == '["implement","pr"]' && "$(jq -r '.skills | length' "$M")" == 9 ]] || fail "project_owned 해제가 매니페스트에 반영되지 않음: $(jq -c '{project_owned, skills}' "$M")"
# upstream 이름(code-review)으로 적어도 저장소 이름(ticket-review)으로 읽는다 — 그대로 두면 skip 뒤 "not in this kit's skill set" 으로 지워졌다
jq '.project_owned += ["code-review"]' "$M" > "$M.tmp" && mv "$M.tmp" "$M"
echo 'local again' >> "$W/.agents/skills/ticket-review/SKILL.md"
out="$(sync_run)" || fail "project_owned=code-review 동기화 실패: $out"
grep -q 'local again' "$W/.agents/skills/ticket-review/SKILL.md" && [[ -d "$W/.agents/skills/ticket-review" ]] || fail "project_owned 의 code-review 가 ticket-review 로 읽히지 않음: $out"
[[ "$(jq -c '.project_owned' "$M")" == '["implement","pr","ticket-review"]' ]] || fail "매니페스트 project_owned 가 저장소 이름으로 정규화되지 않음: $(jq -c .project_owned "$M")"
# 매니페스트 commit 을 받지 못하면(이력 재작성) 판정할 수 없다고 알린다 — 조용히 덮어쓰지 않는다
jq '.project_owned = ["implement","pr"] | .commit = "0000000000000000000000000000000000000000"' "$M" > "$M.tmp" && mv "$M.tmp" "$M"
out="$(sync_run)" || fail "모르는 commit 으로 동기화 실패: $out"
grep -q 'could not compare with the previous sync' <<<"$out" && grep -q '0000000' <<<"$out" || fail "비교 불가 안내가 없음: $out"
! grep -q 'overwrote local edits' <<<"$out" || fail "비교하지 못했는데 로컬 수정이라고 알림: $out"
echo "ok  매니페스트 project_owned · 덮어쓴 로컬 수정 안내(#20)"

# 0.6 이하 설치본의 동기화: 매니페스트가 .claude/skills/.mattpocock.json 에 있고 스킬이 실제 디렉터리로 커밋돼 있다
# → --check 는 옛 매니페스트를 읽어 kept 를 알리고(바꾸지 않음), 동기화는 git mv 로 옮기고 링크·새 매니페스트를 둔다
W6="$T/sync06"; mkdir -p "$W6/.claude/skills"; git -C "$W6" init -q -b main
for sk in tdd ticket-review wizard; do mkdir -p "$W6/.claude/skills/$sk"; echo old > "$W6/.claude/skills/$sk/SKILL.md"; done
printf '{"skills":["tdd","ticket-review","wizard"],"workflow":false}\n' > "$W6/.claude/skills/.mattpocock.json"
git -C "$W6" add -A >/dev/null; git -C "$W6" -c user.name=t -c user.email=t@t commit -q -m "0.6"
sync6() { (cd "$W6" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" bash "$SYNC" "$@" 2>&1); }
rc=0; out="$(sync6 --check)" || rc=$?
[[ $rc -eq 0 ]] && grep -q '1 skills from an earlier install are outside the selected sets (wizard)' <<<"$out" || fail "옛 매니페스트로 --check 가 kept 를 못 읽음(rc=$rc): $out"
[[ -f "$W6/.claude/skills/.mattpocock.json" && -z "$(git -C "$W6" status --porcelain)" ]] || fail "--check 가 저장소를 바꿈"
out="$(sync6)" || fail "0.6 배치에서 동기화 실패: $out"
grep -q 'moved   3 skills from .claude/skills/ to .agents/skills/' <<<"$out" || fail "배치 이동 안내가 없음: $out"
[[ -f "$W6/.agents/skills/.mattpocock.json" && ! -e "$W6/.claude/skills/.mattpocock.json" ]] || fail "매니페스트가 .agents/skills 로 옮겨지지 않음"
for sk in tdd ticket-review wizard; do
  [[ -d "$W6/.agents/skills/$sk" && ! -L "$W6/.agents/skills/$sk" && -L "$W6/.claude/skills/$sk" && "$(cat "$W6/.claude/skills/$sk/SKILL.md")" != old ]] || fail "0.6 배치: $sk 가 옮겨지고 동기화되고 링크되지 않음"
done
git -C "$W6" status --porcelain | grep -q '^RM .claude/skills/wizard/SKILL.md -> .agents/skills/wizard/SKILL.md' || fail "0.6 배치: git mv 로 옮기지 않음(이력 끊김): $(git -C "$W6" status --porcelain)"
[[ "$(jq -c '.kept' "$W6/.agents/skills/.mattpocock.json")" == '["wizard"]' ]] || fail "0.6 배치: kept 가 이어지지 않음"
sync6 >/dev/null || fail "옮긴 뒤 재동기화 실패"
echo "ok  0.6 → .agents/skills 배치 마이그레이션(동기화)"

# 충돌 검사(--check): 가짜 HOME 으로 다섯 경우. 종료 0 없음 · 1 경고 · 3 차단
K="$T/check"; mkdir -p "$K/.claude"; git -C "$K" init -q -b main; H="$T/home"; mkdir -p "$H/.claude"
chk() { (cd "$K" && HOME="$H" CLAUDE_CONFIG_DIR="$H/.claude" bash "$SYNC" --check "$@" 2>&1); }
chk >/dev/null && echo "ok  --check 깨끗" || fail "깨끗한 저장소에서 --check 가 0 이 아님"
mkdir -p "$H/.claude/skills/tdd"; echo x > "$H/.claude/skills/tdd/SKILL.md"
rc=0; out="$(chk)" || rc=$?; [[ $rc -eq 1 ]] && grep -q 'global' <<<"$out" && grep -q '~/.claude/skills/tdd' <<<"$out" || fail "글로벌 스킬 경고(1) 아님: rc=$rc $out"
mkdir -p "$K/.claude/skills/code-review"; echo x > "$K/.claude/skills/code-review/SKILL.md"
rc=0; out="$(chk)" || rc=$?; [[ $rc -eq 1 ]] && grep -q 'builtin-shadow' <<<"$out" || fail "code-review 디렉터리 경고 아님: $out"
printf '{"enabledPlugins":{"mattpocock-skills@mattpocock":true}}\n' > "$K/.claude/settings.json"
rc=0; out="$(chk)" || rc=$?; grep -q 'plugin mattpocock-skills@mattpocock is enabled' <<<"$out" || fail "플러그인 경고 없음: $out"
printf '{"enabledPlugins":{"mattpocock-skills@mattpocock":false}}\n' > "$K/.claude/settings.local.json"
rc=0; out="$(chk)" || rc=$?; grep -q 'plugin mattpocock' <<<"$out" && fail "local 의 false 가 project 의 true 를 덮어야 한다"
rm "$K/.claude/settings.local.json"
printf '{"version":1,"skills":{"tdd":{"source":"mattpocock/skills","sourceType":"github"}}}\n' > "$K/skills-lock.json"
rc=0; out="$(chk --json)" || rc=$?; [[ $rc -eq 3 ]] || fail "skills-lock.json 이 차단(3)이 아님: rc=$rc"
jq -e 'type == "array" and (map(.kind) | index("skills-cli") != null) and (map(.kind) | index("plugin") != null) and (map(.kind) | index("global") != null) and (map(.kind) | index("builtin-shadow") != null)' <<<"$out" >/dev/null || fail "--json 결과가 네 종류를 담지 않음: $out"
jq -e '.[] | select(.kind == "plugin") | .fix | test("claude plugin disable mattpocock-skills@mattpocock --scope project")' <<<"$out" >/dev/null || fail "플러그인 해결 명령 없음"
rm "$K/skills-lock.json"; mkdir -p "$K/.agents/skills/tdd"; ln -s ../../.agents/skills/tdd "$K/.claude/skills/tdd"
rc=0; out="$(chk)" || rc=$?; [[ $rc -eq 1 ]] && ! grep -q 'symbolic link' <<<"$out" || fail "이 키트 배치의 링크(.claude/skills/tdd → ../../.agents/skills/tdd)를 차단함: rc=$rc $out"
mkdir -p "$T/elsewhere/ticket-review"; ln -s "$T/elsewhere/ticket-review" "$K/.claude/skills/ticket-review"
rc=0; out="$(chk)" || rc=$?; [[ $rc -eq 3 ]] && grep -q 'symbolic link to' <<<"$out" || fail "다른 곳을 가리키는 링크가 차단(3)이 아님: rc=$rc $out"
rm "$K/.claude/skills/ticket-review"
# --agent codex: 플러그인·~/.claude/skills 검사는 Claude Code 의 일이라 하지 않고, ~/.agents/skills 의 같은 이름은 알림(둘 다 선택기에 보임)
rc=0; out="$(chk --agent codex)" || rc=$?
grep -q 'plugin mattpocock' <<<"$out" && fail "--agent codex 인데 플러그인 경고가 나옴: $out"
grep -q '~/.claude/skills/tdd' <<<"$out" && fail "--agent codex 인데 ~/.claude/skills 경고가 나옴: $out"
mkdir -p "$T/agentshome/skills/tdd"; echo x > "$T/agentshome/skills/tdd/SKILL.md"
rc=0; out="$(cd "$K" && HOME="$H" CLAUDE_CONFIG_DIR="$H/.claude" CODEX_AGENTS_HOME="$T/agentshome" bash "$SYNC" --check --agent codex 2>&1)" || rc=$?
grep -q '~/.agents/skills/tdd exists' <<<"$out" || fail "--agent codex 가 ~/.agents/skills 의 같은 이름을 알리지 않음: $out"
(cd "$K" && bash "$SYNC" --check --agent bogus >/dev/null 2>&1) && fail "모르는 --agent 를 거절해야 한다"
echo "ok  --check 다섯 경우·종료 코드·--json·배치 링크·--agent codex"

# 새 설치의 workflow 기본값(#26): 플러그인이 이 저장소에 켜져 있으면 core 만(2개), 없으면 core + workflow(9개). 매니페스트가 있으면 지난 선택.
# plugin finding 은 알림(rc 0). --agent codex 는 플러그인을 보지 않는다. npx 껍질 --yes 와 install.sh 도 같은 규칙
F="$T/fresh"; mkdir -p "$F"; git -C "$F" init -q -b main
fsync() { (cd "$F" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" bash "$SYNC" "$@" 2>&1); }
out="$(fsync)" || fail "새 설치(플러그인 없음) 동기화 실패: $out"
[[ "$(jq -r '.skills | length' "$F/.agents/skills/.mattpocock.json")" == 9 && "$(jq -r .workflow "$F/.agents/skills/.mattpocock.json")" == true ]] || fail "플러그인 없는 새 설치가 core + workflow(9개)가 아님: $(jq -c . "$F/.agents/skills/.mattpocock.json")"
grep -q 'planning skills: vendored — no mattpocock-skills plugin' <<<"$out" || fail "새 설치 요약에 기본값 근거가 없음: $out"
out="$(fsync --no-workflow)" || fail "--no-workflow 실패: $out"
[[ "$(jq -r '.skills | length' "$F/.agents/skills/.mattpocock.json")" == 2 ]] || fail "--no-workflow 가 7개를 지우지 않음"
grep -q 'planning skills:' <<<"$out" && fail "명시 플래그인데 기본값 근거가 찍힘: $out"
out="$(fsync)" || fail "재동기화 실패: $out"
[[ "$(jq -r '.skills | length' "$F/.agents/skills/.mattpocock.json")" == 2 ]] && grep -q "planning skills: not vendored — the previous install's choice" <<<"$out" || fail "재설치가 지난 선택(끔)을 잇지 않음: $out"
P="$T/fresh-plugin"; mkdir -p "$P/.claude"; git -C "$P" init -q -b main
printf '{"enabledPlugins":{"mattpocock-skills@mattpocock":true}}\n' > "$P/.claude/settings.json"
psync() { (cd "$P" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" bash "$SYNC" "$@" 2>&1); }
rc=0; out="$(psync --check)" || rc=$?
[[ $rc -eq 0 ]] && grep -q 'plugin mattpocock-skills@mattpocock is enabled for this repo' <<<"$out" || fail "플러그인만 켜진 저장소의 --check 가 알림(0)이 아님: rc=$rc $out"
out="$(psync)" || fail "새 설치(플러그인 켜짐) 동기화 실패: $out"
[[ "$(jq -r '.skills | length' "$P/.agents/skills/.mattpocock.json")" == 2 && "$(jq -r .workflow "$P/.agents/skills/.mattpocock.json")" == false ]] || fail "플러그인 켜진 새 설치가 core 만(2개)이 아님: $(jq -c . "$P/.agents/skills/.mattpocock.json")"
grep -q 'planning skills: not vendored — plugin mattpocock-skills@mattpocock is enabled' <<<"$out" || fail "플러그인 요약 근거 없음: $out"
out="$(psync --workflow)" || fail "플러그인 켜진 저장소 --workflow 실패: $out"
[[ "$(jq -r '.skills | length' "$P/.agents/skills/.mattpocock.json")" == 9 ]] || fail "--workflow 가 플러그인 기본값을 덮지 못함"
out="$(psync)" || fail "재동기화 실패: $out"
[[ "$(jq -r '.skills | length' "$P/.agents/skills/.mattpocock.json")" == 9 ]] || fail "재설치가 지난 선택(켬)을 플러그인 때문에 뒤집음"
X="$T/fresh-codex"; mkdir -p "$X/.claude"; git -C "$X" init -q -b main
printf '{"enabledPlugins":{"mattpocock-skills@mattpocock":true}}\n' > "$X/.claude/settings.json"
out="$(cd "$X" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" bash "$SYNC" --agent codex 2>&1)" || fail "codex 새 설치 실패: $out"
[[ "$(jq -r '.skills | length' "$X/.agents/skills/.mattpocock.json")" == 9 ]] || fail "--agent codex 새 설치가 플러그인을 보고 workflow 를 껐다"
# 설치기 두 경로: npx 껍질 --yes(플러그인 없음 → 9개, 켜짐 → 2개), install.sh(플러그인 켜짐 → 2개)
N1="$T/init-noplugin"; mkdir -p "$N1"; git -C "$N1" init -q -b main; git -C "$N1" commit -q --allow-empty -m init
out="$(cd "$N1" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" node "$KIT/bin/ticket-loop-kit.js" init --yes --no-github --no-git-credential --no-orca 2>&1)" || fail "npx 껍질 init(플러그인 없음) 실패: $out"
[[ "$(jq -r '.skills | length' "$N1/.agents/skills/.mattpocock.json")" == 9 && -L "$N1/.claude/skills/to-spec" ]] || fail "npx 껍질 --yes 가 플러그인 없는 새 설치에 기획 스킬을 들이지 않음: $out"
N2="$T/init-plugin"; mkdir -p "$N2/.claude"; git -C "$N2" init -q -b main; git -C "$N2" commit -q --allow-empty -m init
printf '{"enabledPlugins":{"mattpocock-skills@mattpocock":true}}\n' > "$N2/.claude/settings.json"
out="$(cd "$N2" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" node "$KIT/bin/ticket-loop-kit.js" init --yes --no-github --no-git-credential --no-orca 2>&1)" || fail "npx 껍질 init(플러그인 켜짐) 실패: $out"
[[ "$(jq -r '.skills | length' "$N2/.agents/skills/.mattpocock.json")" == 2 && ! -e "$N2/.claude/skills/to-spec" ]] || fail "npx 껍질 --yes 가 플러그인 켜진 새 설치에 기획 스킬을 들임: $out"
grep -q 'plugin mattpocock-skills@mattpocock is enabled' <<<"$out" || fail "npx 껍질이 플러그인 알림을 보여 주지 않음: $out"
jq -e '.enabledPlugins["mattpocock-skills@mattpocock"] == true' "$N2/.claude/settings.json" >/dev/null || fail "--yes 가 플러그인을 껐다(기본은 두는 것)"
N3="$T/install-plugin"; mkdir -p "$N3/.claude"; git -C "$N3" init -q -b main; git -C "$N3" commit -q --allow-empty -m init
printf '{"enabledPlugins":{"mattpocock-skills@mattpocock":true}}\n' > "$N3/.claude/settings.json"
out="$(cd "$N3" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" MATTPOCOCK_UPSTREAM="$U" KIT_DIR="$KIT" bash "$KIT/install.sh" --no-github --no-git-credential --no-orca 2>&1)" || fail "install.sh(플러그인 켜짐) 실패: $out"
[[ "$(jq -r '.skills | length' "$N3/.agents/skills/.mattpocock.json")" == 2 ]] || fail "install.sh 가 플러그인 켜진 새 설치에 기획 스킬을 들임"
grep -q 'Skill conflicts found' <<<"$out" && fail "플러그인 알림만 있는데 install.sh 가 충돌 경고를 냄: $out"
echo "ok  새 설치 workflow 기본값: 플러그인 없음 9개 · 켜짐 2개 · 지난 선택 유지 · codex · npx/install.sh"

# 차단 충돌이면 install.sh 와 npx 껍질은 파일을 놓기 전에 멈춘다. --no-skills 면 진행한다
B="$T/blocked"; mkdir -p "$B"; git -C "$B" init -q -b main; git -C "$B" commit -q --allow-empty -m init
printf '{"version":1,"skills":{"tdd":{"source":"mattpocock/skills"}}}\n' > "$B/skills-lock.json"
(cd "$B" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" KIT_DIR="$KIT" bash "$KIT/install.sh" --no-github --no-git-credential --no-orca >/dev/null 2>&1) && fail "차단 충돌에서 install.sh 가 멈추지 않음"
[[ ! -e "$B/scripts/ticket-loop.sh" ]] || fail "차단 충돌인데 파일을 놓음"
(cd "$B" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" node "$KIT/bin/ticket-loop-kit.js" init --yes --no-github --no-git-credential --no-orca >/dev/null 2>&1) && fail "차단 충돌에서 npx 껍질이 멈추지 않음"
[[ ! -e "$B/scripts/ticket-loop.sh" ]] || fail "npx 껍질이 차단 충돌인데 파일을 놓음"
(cd "$B" && HOME="$T/emptyhome" CLAUDE_CONFIG_DIR="$T/emptyhome/.claude" node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential --no-orca >/dev/null 2>&1) || fail "--no-skills 로는 진행해야 한다"
[[ -x "$B/scripts/ticket-loop.sh" ]] || fail "--no-skills 설치가 파일을 놓지 않음"
echo "ok  차단 충돌에서 설치 중단"

(cd "$T" && bash scripts/ticket-loop.sh --help >/dev/null) || fail "ticket-loop.sh --help"
echo "ok  ticket-loop.sh --help"

# 백엔드마다 같은 함수 집합을 구현해야 한다(공통부는 backend_* 만 부른다)
for b in orca cmux tmux; do
  for f in check worktree_create worktree_remove worktree_find worktree_sweep send type interrupt wait_idle tail set_status; do
    grep -qE "^${b}_${f}\(\)" "$KIT/files/scripts/ticket-loop.sh" || fail "백엔드 ${b} 에 ${b}_${f} 함수가 없다"
  done
done
grep -qE '^backend_[a-z_]+\(\)' "$KIT/files/scripts/ticket-loop.sh" || fail "backend_* 디스패치 함수가 없다"
# 공통부에서 백엔드 CLI를 직접 부르면 안 된다(백엔드 절 밖의 orca_json / "$CMUX_CLI")
awk '/^# ---------- 백엔드 ----------/{on=1} /^# ----- 공통 -----/{on=0} !on && !/^\s*#/ && /orca_json|\$CMUX_CLI|\$ORCA_CLI|\$TMUX_CLI/' \
  "$KIT/files/scripts/ticket-loop.sh" | grep -v '^ORCA_CLI=\|^elif\|^if \[\[ -n "\${ORCA_CLI\|CMUX_CLI="' | grep -q . \
  && fail "백엔드 절 밖에서 백엔드 CLI를 직접 부른다: $(awk '/^# ---------- 백엔드 ----------/{on=1} /^# ----- 공통 -----/{on=0} !on && !/^\s*#/ && /orca_json|\$CMUX_CLI/' "$KIT/files/scripts/ticket-loop.sh" | head -3)"
echo "ok  백엔드 함수 집합·분리"

# Orca 백엔드 함수를 가짜 orca 로 한 번씩 부른다 — set -u 아래에서 미정의 변수·인용 실수를 잡는다(실제 티켓에서만 도는 경로)
F="$T/fake"; mkdir -p "$F"
cat > "$F/orca" <<'SH'
#!/bin/bash
echo '{"ok":true,"result":{"send":{"accepted":true},"terminal":{"tail":["Claude Code","[Opus 5.5 | Max]"]},"wait":{"satisfied":true},"worktree":{"id":"wt1::/tmp/wt1"},"agentTerminalHandle":"t1","repos":[{"id":"r1","gitRemoteIdentity":{"canonicalKey":"github.com/o/r"}}]}}'
SH
chmod +x "$F/orca"
sed -n '/^# ---------- 백엔드 ----------/,/^# ----- 공통 -----/p' "$KIT/files/scripts/ticket-loop.sh" > "$F/backend.sh"
cat > "$F/run.sh" <<'SH'
set -euo pipefail
BACKEND=orca; ORCA_CLI=orca; CMUX_CLI=cmux; TMUX_CLI=tmux; TMUX_SESSION=""; OWNER_REPO=o/r; ROOT=/tmp; MAIN_WT=/tmp; BASE_BRANCH=main; BRANCH_PREFIX=issue-; AGENT=claude; SKILL_PREFIX=/
AGENT_RESTART_CMD=claude; TERMINAL_RETRY=1; TERMINAL_RETRY_SEC=0; IDLE_POLL_SEC=0; WORKTREE_DIR=""; WORKTREE_SETUP_CMD=""
TERMINAL_UNRESPONSIVE_SEC=600; TERMINAL_UNRESPONSIVE_LOG_SEC=60; REACH_STATE_DIR="$PWD/term-$BACKEND"; mkdir -p "$REACH_STATE_DIR"
log() { :; }; die() { echo "die: $*" >&2; exit 1; }
source "$1"
orca_check; [[ "$REPO_ID" == r1 ]] || die "REPO_ID"
orca_set_status wt1 in-progress; orca_set_status wt1 todo "" "comment"; orca_set_status wt1 in-review 7 "PR #7"; orca_set_status wt1 completed 7 "done"
orca_send t1 "hello"; orca_type t1 "claude x"; orca_interrupt t1; orca_wait_idle t1 1000; [[ "$(orca_tail t1 | tail -n1)" == "[Opus 5.5 | Max]" ]] || die "tail"
orca_worktree_remove wt1 /tmp/wt1
cmux_set_status ws1 in-review 7 "x" || true   # cmux 는 소켓이 없어 실패해도 되지만 unbound 는 안 된다
echo ok
SH
(cd "$F" && PATH="$F:$PATH" bash run.sh "$F/backend.sh" >/dev/null) || fail "Orca 백엔드 함수 호출 실패(set -u)"
echo "ok  Orca 백엔드 함수 가짜 호출"

# orca_worktree_create(#41): Orca 1.4.244 는 worktree create --agent 결과를 result.launch 에 싣는다(핸들 launch.outcome.handle, 워크트리
# launch.worktreeId, result.worktree 는 빠질 수 있다). 옛 호스트는 result.agentTerminalHandle. 채팅(structured)이면 멈추고,
# --surface terminal 은 CLI 도움말과 호스트 capability 가 둘 다 있을 때만 넘긴다. 받은 인자는 $FAKE_ARGS 에 남긴다
WC="$T/wtcreate"; mkdir -p "$WC"
cat > "$WC/orca" <<'SH'
#!/bin/bash
case "$1 $2 $3" in
  "repo list --json") echo '{"ok":true,"result":{"repos":[{"id":"r1","gitRemoteIdentity":{"canonicalKey":"github.com/o/r"}}]}}' ;;
  "worktree create --help") [[ -z "${FAKE_HELP_SURFACE:-}" ]] || echo '  --surface chat|terminal Start the agent as a chat or in a terminal' ;;
  "status --json ") echo "{\"ok\":true,\"result\":{\"runtime\":{\"capabilities\":${FAKE_CAPS:-[]}}}}" ;;
  "worktree create --repo") printf '%s\n' "$@" > "$FAKE_ARGS"; cat "$FAKE_CREATE" ;;
  *) echo "fake orca: $*" >&2; exit 9 ;;
esac
SH
chmod +x "$WC/orca"
cat > "$WC/run.sh" <<'SH'
set -euo pipefail
BACKEND=orca; ORCA_CLI=orca; CMUX_CLI=cmux; TMUX_CLI=tmux; TMUX_SESSION=""; OWNER_REPO=o/r; ROOT=/tmp; MAIN_WT=/tmp; BASE_BRANCH=main; BRANCH_PREFIX=issue-; AGENT=claude; SKILL_PREFIX=/
AGENT_RESTART_CMD=claude; TERMINAL_RETRY=1; TERMINAL_RETRY_SEC=0; IDLE_POLL_SEC=0; WORKTREE_DIR=""; WORKTREE_SETUP_CMD=""
log() { echo "log: $*"; }; die() { echo "die: $*"; exit 1; }
source "$1"
orca_check
orca_worktree_create 7 "/implement 7"
echo "WT=$WT|WT_PATH=$WT_PATH|HANDLE=$HANDLE"
SH
wtc() {  # $1 결과 JSON, 나머지는 환경(FAKE_HELP_SURFACE=1, FAKE_CAPS='[…]') → 표준 출력 마지막 줄
  printf '%s' "$1" > "$WC/created.json"; shift
  (cd "$WC" && env PATH="$WC:$PATH" FAKE_CREATE="$WC/created.json" FAKE_ARGS="$WC/args" "$@" bash run.sh "$F/backend.sh" 2>&1 | tail -n1)
}
LAUNCH_T='{"ok":true,"result":{"worktree":{"id":"r1::/w/issue-7"},"launch":{"worktreeId":"r1::/w/issue-7","outcome":{"kind":"terminal","handle":"term_new"},"prompt":{"outcome":"handed-to-terminal"}}}}'
SURF=(FAKE_HELP_SURFACE=1 'FAKE_CAPS=["agent.launch.v2","agent.launch.surface.v1"]')
[[ "$(wtc "$LAUNCH_T" "${SURF[@]}")" == "WT=r1::/w/issue-7|WT_PATH=/w/issue-7|HANDLE=term_new" ]] || fail "orca_worktree_create(새 모양): $(wtc "$LAUNCH_T" "${SURF[@]}")"
grep -qxF -- '--surface' "$WC/args" && [[ "$(grep -A1 -xF -- '--surface' "$WC/args" | tail -n1)" == terminal ]] || fail "CLI·호스트가 다 아는데 --surface terminal 을 넘기지 않음: $(tr '\n' ' ' < "$WC/args")"
NO_WT='{"ok":true,"result":{"lineage":null,"launch":{"worktreeId":"r1::/w/issue-7","outcome":{"kind":"terminal","handle":"term_new"}}}}'
[[ "$(wtc "$NO_WT" "${SURF[@]}")" == "WT=r1::/w/issue-7|WT_PATH=/w/issue-7|HANDLE=term_new" ]] || fail "orca_worktree_create(result.worktree 없음): $(wtc "$NO_WT" "${SURF[@]}")"
OLD='{"ok":true,"result":{"worktree":{"id":"r1::/w/issue-7"},"agentTerminalHandle":"t_old"}}'
[[ "$(wtc "$OLD")" == "WT=r1::/w/issue-7|WT_PATH=/w/issue-7|HANDLE=t_old" ]] || fail "orca_worktree_create(옛 모양): $(wtc "$OLD")"
grep -qxF -- '--surface' "$WC/args" && fail "--surface 를 모르는 CLI 에 넘김"
wtc "$OLD" FAKE_HELP_SURFACE=1 >/dev/null; grep -qxF -- '--surface' "$WC/args" && fail "호스트가 agent.launch.surface.v1 을 알리지 않는데 --surface 를 넘김(재시작 전 앱이 거절한다)"
CHAT='{"ok":true,"result":{"worktree":{"id":"r1::/w/issue-7"},"launch":{"worktreeId":"r1::/w/issue-7","outcome":{"kind":"structured","handle":"agent_1","sessionId":"s1"}}}}'
[[ "$(wtc "$CHAT")" == "die: The agent started as a chat, not a terminal"* ]] || fail "orca_worktree_create(채팅): $(wtc "$CHAT")"
LOST='{"ok":true,"result":{"worktree":{"id":"r1::/w/issue-7"},"launch":{"worktreeId":"r1::/w/issue-7","outcome":{"kind":"terminal","handle":"term_new"},"prompt":{"outcome":"failed"}}}}'
printf '%s' "$LOST" > "$WC/created.json"
out="$(cd "$WC" && PATH="$WC:$PATH" FAKE_CREATE="$WC/created.json" FAKE_ARGS="$WC/args" bash run.sh "$F/backend.sh" 2>&1)" || fail "orca_worktree_create(프롬프트 미도착)이 멈춤: $out"
grep -qF "log: warn #7: Orca reports the prompt as 'failed'" <<<"$out" && grep -qxF 'WT=r1::/w/issue-7|WT_PATH=/w/issue-7|HANDLE=term_new' <<<"$out" \
  || fail "orca_worktree_create(프롬프트 미도착): 경고 없이 지나가거나 핸들을 놓침: $out"
NONE='{"ok":true,"result":{"worktree":{"id":"r1::/w/issue-7"}}}'
[[ "$(wtc "$NONE")" == "die: No agent terminal handle returned (r1::/w/issue-7)" ]] || fail "orca_worktree_create(핸들 없음): $(wtc "$NONE")"
echo "ok  orca_worktree_create — Orca 1.4.244 의 result.launch 와 옛 모양, 채팅이면 멈춤, --surface 는 CLI·호스트가 다 알 때만(#41)"

# orca_wait_idle 이 예상 밖 응답으로 끝났을 때(#72·#61): 터미널을 읽을 수 있으면 계속 기다림(1). 못 읽으면 원인대로 — 앱이 답했는데 터미널이
# 없으면(terminal_handle_stale) 3, 앱에 닿지 못했고 앱도 꺼졌으면(runtime_unavailable, status 의 app.running false) 3, 앱에 닿지 못했지만
# 앱 프로세스는 있으면 기다렸다가 회복한다. 가짜 orca: terminal wait 은 FAKE_WAIT 그대로, terminal read 는 FAKE_READ_DOWN_FILE 의 횟수만큼
# FAKE_READ_ERR 로 실패한 뒤 성공, status 는 FAKE_APP_RUNNING=1 이면 앱 프로세스가 있다(Orca 1.4.224 의 꺼진 앱 모양 running:false·pid:null)
OW="$T/orcawait"; mkdir -p "$OW"
cat > "$OW/orca" <<'SH'
#!/bin/bash
case "$1 $2" in
  "terminal wait") printf '%s' "${FAKE_WAIT:-}" ;;
  "terminal read")
    left="$(cat "$FAKE_READ_DOWN_FILE")"
    if [[ "$left" -gt 0 ]]; then echo $(( left - 1 )) > "$FAKE_READ_DOWN_FILE"; echo "{\"ok\":false,\"error\":{\"code\":\"${FAKE_READ_ERR}\"}}"; exit 1; fi
    echo '{"ok":true,"result":{"terminal":{"tail":["x"]}}}' ;;
  "status --json")
    if [[ "${FAKE_APP_RUNNING:-0}" == 1 ]]; then echo '{"ok":true,"result":{"app":{"running":true,"pid":4242}}}'
    else echo '{"ok":true,"result":{"app":{"running":false,"pid":null}}}'; fi ;;
  *) echo "fake orca: $*" >&2; exit 9 ;;
esac
SH
chmod +x "$OW/orca"
cat > "$OW/run.sh" <<'SH'
set -euo pipefail
BACKEND=orca; BACKEND_NAME=Orca; ORCA_CLI=orca; CMUX_CLI=cmux; TMUX_CLI=tmux; TMUX_SESSION=""; OWNER_REPO=o/r; ROOT=/tmp; MAIN_WT=/tmp; BASE_BRANCH=main; BRANCH_PREFIX=issue-; AGENT=claude; SKILL_PREFIX=/
AGENT_RESTART_CMD=claude; TERMINAL_RETRY=2; TERMINAL_RETRY_SEC=0; IDLE_POLL_SEC=0; WORKTREE_DIR=""; WORKTREE_SETUP_CMD=""
TERMINAL_UNRESPONSIVE_SEC=600; TERMINAL_UNRESPONSIVE_LOG_SEC=60; REACH_STATE_DIR="$PWD/term"
log() { printf '%s\n' "$*" >> "$PWD/log"; }; die() { echo "die: $*" >&2; exit 1; }
source "$1"
ow_case() {   # $1 실패할 terminal read 수, 나머지는 환경(VAR=값) → "종료 코드|멈춤 사유 구절"
  local rc=0; rm -rf "$REACH_STATE_DIR"; mkdir -p "$REACH_STATE_DIR"; : > log; echo "$1" > "$PWD/rdown"; shift
  ( export FAKE_READ_DOWN_FILE="$PWD/rdown" "$@"; orca_wait_idle t1 60000 ) || rc=$?
  echo "$rc|$(terminal_lost_why t1)"
}
out="$(ow_case 0 FAKE_WAIT=)"; [[ "$out" == 1\|* ]] || die "#72: wait 이 빈 출력인데 터미널은 읽힌다: $out (기대 1)"
grep -q '^warn terminal t1: unexpected wait response (empty output) — terminal is alive, keep waiting$' log || die "#72 안내 줄이 없다: $(cat log)"
out="$(ow_case 100 'FAKE_WAIT={"ok":false,"error":{"code":"terminal_handle_stale"}}' FAKE_READ_ERR=terminal_handle_stale FAKE_APP_RUNNING=1)"
[[ "$out" == "3|the terminal no longer exists" ]] || die "앱이 답했는데 터미널이 없다(terminal_handle_stale): $out"
! grep -q 'its process is running' log || die "terminal_handle_stale 인데 응답 없음으로 기다렸다: $(cat log)"
out="$(ow_case 100 'FAKE_WAIT={"ok":false,"error":{"code":"runtime_unavailable"}}' FAKE_READ_ERR=runtime_unavailable)"
[[ "$out" == "3|the Orca app is not running" ]] || die "앱이 꺼졌다(runtime_unavailable, running false): $out"
out="$(ow_case 5 'FAKE_WAIT={"ok":false,"error":{"code":"runtime_timeout"}}' FAKE_READ_ERR=runtime_timeout FAKE_APP_RUNNING=1)"
[[ "$out" == 1\|* ]] || die "앱 프로세스가 있는데 TERMINAL_RETRY(2)보다 긴 다섯 번 못 읽은 뒤 회복한 대기: $out (기대 1)"
grep -q '^warn terminal t1: cannot reach the Orca app, but its process is running' log && grep -q '^ok terminal t1: the Orca app is responding again' log \
  || die "Orca 응답 없음 줄·회복 줄이 없다: $(cat log)"
echo ok
SH
(cd "$OW" && PATH="$OW:$PATH" bash run.sh "$F/backend.sh" >/dev/null) || fail "orca_wait_idle 예상 밖 응답(#72·#61) 가짜 호출 실패"
echo "ok  orca_wait_idle — 예상 밖 wait 응답(#72), 터미널 없음·앱 없음은 3, 앱이 멈췄으면 기다렸다 회복(#61)"

# 터미널 대기 설정(#61): 상수였던 TERMINAL_RETRY·TERMINAL_RETRY_SEC와 새 TERMINAL_UNRESPONSIVE_SEC를 환경변수·loop.env(VAR="${VAR:-값}")로 바꾼다
TC="$(grep -E '^TERMINAL_(RETRY|RETRY_SEC|UNRESPONSIVE_SEC)=' "$KIT/files/scripts/ticket-loop.sh")"
[[ "$(wc -l <<<"$TC")" -eq 3 ]] || fail "TERMINAL_RETRY·TERMINAL_RETRY_SEC·TERMINAL_UNRESPONSIVE_SEC 줄을 찾지 못함: $TC"
tconf() { env -u TERMINAL_RETRY -u TERMINAL_RETRY_SEC -u TERMINAL_UNRESPONSIVE_SEC "$@" bash -c 'set -euo pipefail; [[ ! -f "${LOOPENV:-}" ]] || source "$LOOPENV"; eval "$1"; echo "$TERMINAL_RETRY $TERMINAL_RETRY_SEC $TERMINAL_UNRESPONSIVE_SEC"' _ "$TC"; }
[[ "$(tconf)" == "5 10 600" ]] || fail "터미널 대기 설정의 기본값이 다름: $(tconf) (기대 5 10 600)"
[[ "$(tconf TERMINAL_RETRY=9 TERMINAL_RETRY_SEC=3 TERMINAL_UNRESPONSIVE_SEC=1200)" == "9 3 1200" ]] || fail "환경변수가 터미널 대기 설정을 덮지 않음: $(tconf TERMINAL_RETRY=9 TERMINAL_RETRY_SEC=3 TERMINAL_UNRESPONSIVE_SEC=1200)"
printf '%s\n' 'TERMINAL_UNRESPONSIVE_SEC="${TERMINAL_UNRESPONSIVE_SEC:-900}"' 'TERMINAL_RETRY="${TERMINAL_RETRY:-8}"' > "$T/terminal-loop.env"
[[ "$(tconf LOOPENV="$T/terminal-loop.env")" == "8 10 900" ]] || fail "loop.env 가 터미널 대기 설정을 덮지 않음: $(tconf LOOPENV="$T/terminal-loop.env")"
[[ "$(tconf LOOPENV="$T/terminal-loop.env" TERMINAL_UNRESPONSIVE_SEC=300)" == "8 10 300" ]] || fail "실행할 때 준 환경변수가 loop.env 를 이기지 않음"
for f in docs/loop.md docs/loop.ko.md; do grep -q 'TERMINAL_UNRESPONSIVE_SEC' "$KIT/$f" && grep -q 'TERMINAL_RETRY_SEC' "$KIT/$f" || fail "$f 에 터미널 대기 설정이 없음"; done
for v in TERMINAL_UNRESPONSIVE_SEC TERMINAL_RETRY TERMINAL_RETRY_SEC; do
  grep -q "^#   ${v} " "$KIT/files/scripts/ticket-loop.sh" || fail "루프 스크립트 머리의 환경변수 목록에 ${v} 가 없음"
done
echo "ok  터미널 대기 설정(TERMINAL_RETRY·TERMINAL_RETRY_SEC·TERMINAL_UNRESPONSIVE_SEC)을 환경변수·loop.env 로 바꿈(#61)"

# idle 대기 설정(#69): 상수였던 IDLE_STRIKES·IDLE_RECHECK_SEC와 새 BACKGROUND_WAIT_SEC·BACKGROUND_WAIT_REGEX도 같은 꼴로 바꾼다. 숫자가 아니면 시작하지
# 않는다(종료 코드 2)
IC="$(grep -E '^(IDLE_STRIKES|IDLE_RECHECK_SEC|BACKGROUND_WAIT_SEC)=' "$KIT/files/scripts/ticket-loop.sh"; sed -n '/^# ----- 에이전트 프리셋 -----/,/^# ----- 에이전트 프리셋 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh")"
iconf() { env -u IDLE_STRIKES -u IDLE_RECHECK_SEC -u BACKGROUND_WAIT_SEC -u BACKGROUND_WAIT_REGEX AGENT=claude "$@" bash -c 'set -euo pipefail; [[ ! -f "${LOOPENV:-}" ]] || source "$LOOPENV"; eval "$1"; echo "$IDLE_STRIKES $IDLE_RECHECK_SEC $BACKGROUND_WAIT_SEC $BACKGROUND_WAIT_REGEX"' _ "$IC"; }
[[ "$(iconf)" == "3 30 900 [0-9]+ shells? still running" ]] || fail "idle 대기 설정의 기본값이 다름: $(iconf)"
[[ "$(iconf IDLE_STRIKES=5 IDLE_RECHECK_SEC=60 BACKGROUND_WAIT_SEC=0 BACKGROUND_WAIT_REGEX='jobs? running')" == "5 60 0 jobs? running" ]] || fail "환경변수가 idle 대기 설정을 덮지 않음"
printf '%s\n' 'IDLE_STRIKES="${IDLE_STRIKES:-6}"' 'IDLE_RECHECK_SEC="${IDLE_RECHECK_SEC:-45}"' 'BACKGROUND_WAIT_SEC="${BACKGROUND_WAIT_SEC:-1800}"' 'BACKGROUND_WAIT_REGEX="${BACKGROUND_WAIT_REGEX:-tasks? running}"' > "$T/idle-loop.env"
[[ "$(iconf LOOPENV="$T/idle-loop.env")" == "6 45 1800 tasks? running" ]] || fail "loop.env 가 idle 대기 설정을 덮지 않음: $(iconf LOOPENV="$T/idle-loop.env")"
[[ "$(iconf LOOPENV="$T/idle-loop.env" IDLE_STRIKES=4)" == "4 45 1800 tasks? running" ]] || fail "실행할 때 준 환경변수가 loop.env 를 이기지 않음(idle 대기 설정)"
for v in IDLE_STRIKES=0 IDLE_STRIKES=abc IDLE_RECHECK_SEC=0 IDLE_RECHECK_SEC=30s BACKGROUND_WAIT_SEC=-1 BACKGROUND_WAIT_SEC=15m; do
  rc=0; out="$(cd "$T" && env "$v" bash scripts/ticket-loop.sh --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 2 && "$out" == "${v%%=*} must be "*"(got '${v#*=}')" ]] || fail "$v 인데 시작함(rc=$rc): $out"
done
for v in IDLE_STRIKES IDLE_RECHECK_SEC BACKGROUND_WAIT_SEC BACKGROUND_WAIT_REGEX; do
  grep -q "^#   ${v} " "$KIT/files/scripts/ticket-loop.sh" || fail "루프 스크립트 머리의 환경변수 목록에 ${v} 가 없음"
  for f in docs/loop.md docs/loop.ko.md docs/guide.html; do grep -q "$v" <(sed '/<h3>D\./,$d' "$KIT/$f") || fail "$f 에 ${v} 가 없음"; done
done
echo "ok  idle 대기 설정(IDLE_STRIKES·IDLE_RECHECK_SEC·BACKGROUND_WAIT_SEC·BACKGROUND_WAIT_REGEX)을 환경변수·loop.env 로 바꿈(#69)"

# 정체 감지 설정(#74): STALL_SEC 기본 1800, 0 이면 끔. 같은 꼴로 환경변수·loop.env 로 바꾸고, 0 이상 정수가 아니면 시작하지 않는다(종료 코드 2)
STC="$(grep -E '^STALL_SEC=' "$KIT/files/scripts/ticket-loop.sh")"
stconf() { env -u STALL_SEC "$@" bash -c 'set -euo pipefail; [[ ! -f "${LOOPENV:-}" ]] || source "$LOOPENV"; eval "$1"; echo "$STALL_SEC"' _ "$STC"; }
printf '%s\n' 'STALL_SEC="${STALL_SEC:-3600}"' > "$T/stall-loop.env"
[[ "$(stconf)|$(stconf STALL_SEC=0)|$(stconf LOOPENV="$T/stall-loop.env")|$(stconf LOOPENV="$T/stall-loop.env" STALL_SEC=600)" == "1800|0|3600|600" ]] \
  || fail "STALL_SEC 기본값·환경변수·loop.env: $(stconf)|$(stconf STALL_SEC=0)|$(stconf LOOPENV="$T/stall-loop.env")|$(stconf LOOPENV="$T/stall-loop.env" STALL_SEC=600) (기대 1800|0|3600|600)"
for v in STALL_SEC=abc STALL_SEC=-1 STALL_SEC=30m STALL_SEC=01; do
  rc=0; out="$(cd "$T" && env "$v" bash scripts/ticket-loop.sh --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 2 && "$out" == "STALL_SEC must be 0 or a positive integer (got '${v#*=}')" ]] || fail "$v 인데 시작함(rc=$rc): $out"
done
grep -q "^#   STALL_SEC " "$KIT/files/scripts/ticket-loop.sh" || fail "루프 스크립트 머리의 환경변수 목록에 STALL_SEC 가 없음"
for f in docs/loop.md docs/loop.ko.md docs/stops.md docs/stops.ko.md docs/guide.html; do grep -q 'STALL_SEC' <(sed '/<h3>D\./,$d' "$KIT/$f") || fail "$f 에 STALL_SEC 가 없음"; done
echo "ok  정체 감지 설정(STALL_SEC)을 환경변수·loop.env 로 바꿈, 정수가 아니면 종료 코드 2(#74)"

# 사용량 한도 대기 상한(#12): 기본 10800초(3시간), 0 이면 지금처럼 바로 usage_limit 로 멈춘다. 환경변수·loop.env 로 바꾸고, 정수가 아니면 시작하지
# 않는다(종료 코드 2)
UC="$(grep -E '^USAGE_LIMIT_WAIT_SEC=' "$KIT/files/scripts/ticket-loop.sh")"
uconf() { env -u USAGE_LIMIT_WAIT_SEC "$@" bash -c 'set -euo pipefail; [[ ! -f "${LOOPENV:-}" ]] || source "$LOOPENV"; eval "$1"; echo "$USAGE_LIMIT_WAIT_SEC"' _ "$UC"; }
printf '%s\n' 'USAGE_LIMIT_WAIT_SEC="${USAGE_LIMIT_WAIT_SEC:-7200}"' > "$T/ul-loop.env"
[[ "$(uconf)" == 10800 && "$(uconf USAGE_LIMIT_WAIT_SEC=0)" == 0 && "$(uconf LOOPENV="$T/ul-loop.env")" == 7200 && "$(uconf LOOPENV="$T/ul-loop.env" USAGE_LIMIT_WAIT_SEC=60)" == 60 ]] \
  || fail "USAGE_LIMIT_WAIT_SEC 기본값·환경변수·loop.env: $(uconf) $(uconf LOOPENV="$T/ul-loop.env")"
for v in USAGE_LIMIT_WAIT_SEC=-1 USAGE_LIMIT_WAIT_SEC=3h; do
  rc=0; out="$(cd "$T" && env "$v" bash scripts/ticket-loop.sh --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 2 && "$out" == "USAGE_LIMIT_WAIT_SEC must be 0 or a positive integer (got '${v#*=}')" ]] || fail "$v 인데 시작함(rc=$rc): $out"
done
grep -q "^#   USAGE_LIMIT_WAIT_SEC " "$KIT/files/scripts/ticket-loop.sh" || fail "루프 스크립트 머리의 환경변수 목록에 USAGE_LIMIT_WAIT_SEC 가 없음"
for f in docs/loop.md docs/loop.ko.md docs/stops.md docs/stops.ko.md docs/guide.html files/.agents/skills/loop-triage/SKILL.md; do grep -q USAGE_LIMIT_WAIT_SEC <(sed '/<h3>D\./,$d' "$KIT/$f") || fail "$f 에 USAGE_LIMIT_WAIT_SEC 가 없음"; done
echo "ok  사용량 한도 대기 상한(USAGE_LIMIT_WAIT_SEC)을 환경변수·loop.env 로 바꿈(#12)"

# tmux 백엔드: 가짜 tmux 로 함수를 부르고, 훅 스크립트가 Claude Code(stdin)·Codex(인자) 페이로드를 상태 파일로 옮기는지, 기동 명령에 훅이 붙는지 본다.
# 실제 tmux 3.8 + Claude Code 로는 손으로 확인했다(초기 프롬프트 인자 → running, 응답 끝 → idle, send-keys 제출 → running→idle, /exit → exited)
cat > "$F/tmux" <<'SH'
#!/bin/bash
case "$1" in
  display) case "$*" in *window_name*) echo "issue-7" ;; *pane_id*) [[ -z "${FAKE_PANE_GONE:-}" ]] || exit 1; echo "%0" ;; *) echo "ticket-loop" ;; esac ;;
  send-keys) [[ "${@: -1}" != Enter || -z "${FAKE_STATE:-}" ]] || printf 'running\n' > "$FAKE_STATE" ;;
  capture-pane) printf 'Claude Code\n\n[Opus 5.5 | Max]\n\n\n' ;;
  has-session) exit 1 ;;
  new-session|new-window) echo "@0 %0" ;;
  kill-window|rename-window) ;;
  *) echo "fake tmux: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$F/tmux"
cat > "$F/run-tmux.sh" <<'SH'
set -euo pipefail
export HOME="$2"
BACKEND=tmux; ORCA_CLI=orca; CMUX_CLI=cmux; TMUX_CLI=tmux; TMUX_SESSION=""; OWNER_REPO=o/r; ROOT=/tmp; MAIN_WT=/tmp; BASE_BRANCH=main; BRANCH_PREFIX=issue-; AGENT=claude; SKILL_PREFIX=/
AGENT_RESTART_CMD="claude --dangerously-skip-permissions"; TERMINAL_RETRY=1; TERMINAL_RETRY_SEC=0; IDLE_POLL_SEC=0; SEND_ACCEPT_SEC=15; WORKTREE_DIR=""; WORKTREE_SETUP_CMD=""
TERMINAL_UNRESPONSIVE_SEC=600; TERMINAL_UNRESPONSIVE_LOG_SEC=60; REACH_STATE_DIR="$PWD/term-$BACKEND"; mkdir -p "$REACH_STATE_DIR"
log() { :; }; die() { echo "die: $*" >&2; exit 1; }
source "$1"
tmux_check
[[ "$AGENT_RESTART_CMD" == "claude --dangerously-skip-permissions --settings $HOME/.cache/ticket-loop/o-r/tmux/claude-hooks.json" ]] || die "claude 기동 명령에 --settings 가 안 붙음: $AGENT_RESTART_CMD"
jq -e '[.hooks.UserPromptSubmit, .hooks.Stop, .hooks.Notification, .hooks.SessionEnd] | all(.[0].hooks[0].command | startswith("bash "))' "$TMUX_DIR/claude-hooks.json" >/dev/null || die "claude-hooks.json"
S="$TMUX_DIR/state"
printf '{"hook_event_name":"UserPromptSubmit","cwd":"/w/issue-7"}' | bash "$TMUX_DIR/hook.sh" "$S"; [[ "$(cat "$S/issue-7")" == running ]] || die "UserPromptSubmit"
printf '{"hook_event_name":"Notification","notification_type":"auth_success","cwd":"/w/issue-7"}' | bash "$TMUX_DIR/hook.sh" "$S"; [[ "$(cat "$S/issue-7")" == running ]] || die "무관한 Notification 이 상태를 바꿈"
printf '{"hook_event_name":"Notification","notification_type":"permission_prompt","cwd":"/w/issue-7"}' | bash "$TMUX_DIR/hook.sh" "$S"; [[ "$(cat "$S/issue-7")" == needsInput ]] || die "permission_prompt"
printf '{"hook_event_name":"Stop","cwd":"/w/issue-7"}' | bash "$TMUX_DIR/hook.sh" "$S"; [[ "$(cat "$S/issue-7")" == idle ]] || die "Stop"
printf '{"hook_event_name":"SessionEnd","cwd":"/w/issue-7"}' | bash "$TMUX_DIR/hook.sh" "$S"; [[ "$(cat "$S/issue-7")" == exited ]] || die "SessionEnd"
bash "$TMUX_DIR/hook.sh" "$S" '{"type":"agent-turn-complete","cwd":"/w/issue-7"}'; [[ "$(cat "$S/issue-7")" == idle ]] || die "codex notify"
echo nonsense | bash "$TMUX_DIR/hook.sh" "$S" || die "훅은 알 수 없는 입력에도 0 으로 끝나야 한다"
TMUX_STATE_FILE="$S/issue-7"; export FAKE_STATE="$TMUX_STATE_FILE"
tmux_set_status @0 in-progress; tmux_set_status @0 todo "" "comment"; tmux_set_status @0 in-review 7 "PR #7"; tmux_set_status @0 completed 7 "done"
tmux_wait_idle %0 1000 || die "idle 인데 wait_idle 이 0 이 아님"
printf 'running\n' > "$TMUX_STATE_FILE"; rc=0; tmux_wait_idle %0 0 || rc=$?; [[ $rc -eq 1 ]] || die "running 인데 wait_idle 이 1(타임아웃)이 아님: $rc"
rc=0; FAKE_PANE_GONE=1 tmux_wait_idle %0 0 || rc=$?; [[ $rc -eq 3 && "$(terminal_lost_why %0)" == "the terminal no longer exists" ]] || die "창이 사라졌는데 3·사유가 다름: $rc $(terminal_lost_why %0)"
rc=0; FAKE_PANE_GONE=1 TERMINAL_RETRY=3 tmux_wait_idle %0 0 || rc=$?; [[ $rc -eq 3 ]] || die "TERMINAL_RETRY=3 이면 상한(0)에서 돌아오지 말고 세 번 다 해 본 뒤 3 이어야: $rc"
tmux_send %0 "hello" || die "send"; [[ "$(cat "$TMUX_STATE_FILE")" == running ]] || die "send 뒤 running 이 아님"
tmux_type %0 "claude x"; tmux_interrupt %0
[[ "$(tmux_tail %0 | tail -n1)" == "[Opus 5.5 | Max]" ]] || die "tail"
AGENT=codex AGENT_RESTART_CMD="codex --yolo"; tmux_check
# 셸이 풀면 TOML 배열 한 토큰이어야 한다(printf %q 로 인용해 셸에 치는 값)
eval "set -- $AGENT_RESTART_CMD"; [[ $# -eq 4 && "$4" == "notify=[\"bash\",\"$HOME/.cache/ticket-loop/o-r/tmux/hook.sh\",\"$HOME/.cache/ticket-loop/o-r/tmux/state\"]" ]] || die "codex 기동 명령에 notify 가 안 붙음: $AGENT_RESTART_CMD"
TMUX_STATE_FILE="$S/issue-7"; printf 'idle\n' > "$TMUX_STATE_FILE"; tmux_send %0 "hello" || die "codex send"; [[ "$(cat "$TMUX_STATE_FILE")" == running ]] || die "codex send 뒤 running 이 아님"
(AGENT=other; tmux_check) 2>/dev/null && die "tmux 백엔드는 모르는 에이전트를 거절해야 한다"
# Claude Code 폴더 신뢰: 메인 체크아웃이 ~/.claude.json 에 trust=true 가 아니면 시작 때 막는다(없는 파일·다른 에이전트는 통과)
AGENT=claude; printf '{"projects":{"/tmp":{"hasTrustDialogAccepted":false}}}' > "$HOME/.claude.json"
(tmux_check) 2>/dev/null && die "신뢰하지 않은 메인 체크아웃을 막아야 한다"
printf '{"projects":{"/tmp":{"hasTrustDialogAccepted":true}}}' > "$HOME/.claude.json"; tmux_check
(AGENT=codex; printf '{"projects":{}}' > "$HOME/.claude.json"; tmux_check) || die "codex 는 신뢰 검사를 건너뛰어야 한다"
rm -f "$HOME/.claude.json"
echo ok
SH
mkdir -p "$F/home"
(cd "$F" && PATH="$F:$PATH" bash run-tmux.sh "$F/backend.sh" "$F/home" >/dev/null) || fail "tmux 백엔드 함수 가짜 호출 실패"
echo "ok  tmux 백엔드 함수·훅 가짜 호출"

# cmux 백엔드: 가짜 cmux 로 wait_idle 의 세 경우 — lifecycle idle → 0, lifecycle 빈 값인데 화면은 읽힘 → 계속 기다림(타임아웃 1)과 안내 로그,
# 화면도 못 읽음 → 3(닿지 못함). 2026-10-14 rental-portal #100 에서 빈 값 5번(25초)으로 일하던 워커를 두고 루프가 죽은 오판을 고정한다.
# send 의 다섯 경우 — 붙여 넣은 뒤 lifecycle 이 직전 턴의 idle 에서 running 으로 → 0, 끝까지 idle 이고 화면도 그대로 → 비0, 끝까지 idle 이지만
# 프롬프트가 화면에 찍힘 → 0, lifecycle 빈 값 → 0, paste 거부 → 비0. 2026-10-20 rental-portal #251 에서 붙여 넣은 직후의 묵은 idle 을
# 수리 끝으로 읽어 5초 만에 멈춘 것을 고정한다.
# 화면도 못 읽을 때 원인을 가른다(#61): 앱이 멈춰 소켓이 거절해도 소켓을 쥔 앱 프로세스(가짜 lsof)가 있으면 TERMINAL_UNRESPONSIVE_SEC(경과 시간)까지
# 기다렸다 회복하고, 앱 프로세스·소켓 파일이 없거나 서피스가 not_found 면 TERMINAL_RETRY 대로 3. 응답 없음 시작 시각은 서브셸 호출을 넘어 이어진다.
# workspace create 가 응답 타임아웃으로 실패하면(#63) 앱이 풀리기를 기다려, 만들기 전 목록에 없던 같은 이름·경로의 워크스페이스를 이어받거나
# 없으면 한 번만 다시 만든다. 앱이 없거나 상한을 넘으면 CLI 문구와 "워커가 루프 밖에서 돌 수 있다"를 사유에 싣고 멈춘다
cat > "$F/cmux" <<'SH'
#!/bin/bash
# FAKE_DOWN_FILE 에 적힌 횟수만큼 rpc·read-screen 이 앱에 닿지 못한다(FAKE_DOWN_ERR, 기본은 앱이 멈췄을 때의 Connection refused).
# 그때마다 FAKE_CLOCK 을 FAKE_DOWN_TICK 초 앞당긴다 — 멈춘 앱에는 CLI 호출 하나가 15초씩 걸린다(#61)
down() {
  local left
  [[ -n "${FAKE_DOWN_FILE:-}" ]] || return 1
  left="$(cat "$FAKE_DOWN_FILE")"; [[ "$left" -gt 0 ]] || return 1
  echo $(( left - 1 )) > "$FAKE_DOWN_FILE"
  [[ -z "${FAKE_CLOCK:-}" ]] || echo $(( $(cat "$FAKE_CLOCK") + ${FAKE_DOWN_TICK:-0} )) > "$FAKE_CLOCK"
  echo "${FAKE_DOWN_ERR:-Error: Failed to connect to socket at /tmp/fake-cmux.sock (Connection refused, errno 61)}" >&2
}
case "$1" in
  socket-status) echo '{"socket_path":"/tmp/fake-cmux.sock","socket_path_state":"present"}' ;;
  rpc)
    if down; then exit 1; fi
    lc="${FAKE_LC:-idle}"
    if [[ -n "${FAKE_LC_FILE:-}" ]]; then   # 부를 때마다 한 줄씩, 마지막 줄은 이어진다
      lc="$(head -n 1 "$FAKE_LC_FILE")"
      if [[ "$(wc -l < "$FAKE_LC_FILE")" -gt 1 ]]; then tail -n +2 "$FAKE_LC_FILE" > "$FAKE_LC_FILE.n"; mv "$FAKE_LC_FILE.n" "$FAKE_LC_FILE"; fi
    fi
    [[ "$lc" == none ]] || echo "{\"lifecycle\":\"$lc\"}" ;;
  read-screen)
    if down; then exit 1; fi
    if [[ "${FAKE_SCREEN:-ok}" != ok ]]; then echo "Error: not_found: Workspace not found" >&2; exit 1; fi
    if [[ -n "${FAKE_SCREEN_FILE:-}" ]]; then cat "$FAKE_SCREEN_FILE"; else echo "[Opus 5.5 | Max]"; fi ;;
  paste)   # FAKE_PASTE_SHOWS=1 이면 붙여 넣은 줄이 화면에 찍힌다
    [[ "${FAKE_PASTE_SHOWS:-0}" != 1 ]] || echo "> ${*: -1}" >> "$FAKE_SCREEN_FILE"
    exit "${FAKE_PASTE_RC:-0}" ;;
  workspace)   # 워크스페이스는 FAKE_WS_FILE(JSON 배열)에 둔다(#63)
    case "$2" in
      list)   # FAKE_LIST_BAD=1 이면 앱은 답하지만 목록 모양이 아니다
        if down; then exit 1; fi
        if [[ "${FAKE_LIST_BAD:-0}" == 1 ]]; then echo "OK"; exit 0; fi
        jq -c '{window_id: "win1", workspaces: .}' "$FAKE_WS_FILE" ;;
      create)
        # FAKE_CREATE_FILE 에서 부를 때마다 한 줄씩: ok | made(만들었지만 응답 타임아웃 — 앱이 멈춘 동안 받은 요청을 풀린 뒤 처리한다) |
        # none(만들지 않고 타임아웃) | elsewhere(다른 경로에 만들고 타임아웃) | bad(인자 오류). 타임아웃 뒤 앱은 FAKE_FREEZE 번의 호출 동안 더 멈춰
        # 있다. 부른 횟수는 FAKE_CREATES 의 줄 수
        name=""; cwd=""; shift 2
        while [[ $# -gt 0 ]]; do case "$1" in --name) name="$2"; shift 2 ;; --cwd) cwd="$2"; shift 2 ;; *) shift ;; esac; done
        echo "$name" >> "$FAKE_CREATES"; id="ws-new-$(wc -l < "$FAKE_CREATES" | tr -d ' ')"
        mode="$(head -n 1 "$FAKE_CREATE_FILE")"
        if [[ "$(wc -l < "$FAKE_CREATE_FILE")" -gt 1 ]]; then tail -n +2 "$FAKE_CREATE_FILE" > "$FAKE_CREATE_FILE.n"; mv "$FAKE_CREATE_FILE.n" "$FAKE_CREATE_FILE"; fi
        [[ "$mode" != elsewhere ]] || cwd=/elsewhere
        if [[ "$mode" == ok || "$mode" == made || "$mode" == elsewhere ]]; then
          jq --arg id "$id" --arg t "$name" --arg d "$cwd" '. + [{id: $id, custom_title: $t, has_custom_title: true, current_directory: $d}]' \
            "$FAKE_WS_FILE" > "$FAKE_WS_FILE.n" && mv "$FAKE_WS_FILE.n" "$FAKE_WS_FILE"
        fi
        case "$mode" in
          ok) echo "{\"workspace_id\":\"$id\",\"surface_id\":\"sf-$id\",\"window_id\":\"win1\"}" ;;
          made|none|elsewhere)
            [[ -z "${FAKE_DOWN_FILE:-}" ]] || echo "${FAKE_FREEZE:-0}" > "$FAKE_DOWN_FILE"
            [[ -z "${FAKE_CLOCK:-}" ]] || echo $(( $(cat "$FAKE_CLOCK") + 15 )) > "$FAKE_CLOCK"
            echo "Error: Command timed out" >&2; exit 1 ;;
          *) echo "Error: invalid_params: unknown flag" >&2; exit 1 ;;
        esac ;;
      *) exit 0 ;;
    esac ;;
  list-pane-surfaces)   # FAKE_LPS_DOWN_FILE 에 적힌 횟수만큼은 이 명령만 앱에 닿지 못한다(목록을 읽은 뒤 앱이 다시 멈춤)
    if down; then exit 1; fi
    if [[ -n "${FAKE_LPS_DOWN_FILE:-}" && "$(cat "$FAKE_LPS_DOWN_FILE")" -gt 0 ]]; then
      echo $(( $(cat "$FAKE_LPS_DOWN_FILE") - 1 )) > "$FAKE_LPS_DOWN_FILE"; echo "Error: Command timed out" >&2; exit 1
    fi
    ws=""; while [[ $# -gt 0 ]]; do [[ "$1" != --workspace ]] || ws="$2"; shift; done
    if [[ "${FAKE_NO_SURFACE:-0}" == 1 ]]; then echo "{\"workspace_id\":\"$ws\",\"pane_id\":\"p1\",\"surfaces\":[]}"; exit 0; fi
    echo "{\"workspace_id\":\"$ws\",\"pane_id\":\"p1\",\"surfaces\":[{\"id\":\"sf-$ws\",\"index\":0,\"selected\":true,\"type\":\"terminal\"}]}" ;;
  *) exit 0 ;;
esac
SH
chmod +x "$F/cmux"
# 가짜 lsof -t <경로>: FAKE_APP_PID 가 있으면 그 프로세스가 FAKE_SOCK(기본 socket-status 의 경로)을 쥐고 있다. FAKE_APP_LEFT_FILE 이 있으면
# 거기 적힌 횟수만큼만 보이고 그 뒤로는 앱이 끝난 것이다
cat > "$F/lsof" <<'SH'
#!/bin/bash
[[ "$1" == -t && -n "${FAKE_APP_PID:-}" && "$2" == "${FAKE_SOCK:-/tmp/fake-cmux.sock}" ]] || exit 1
if [[ -n "${FAKE_APP_LEFT_FILE:-}" ]]; then
  left="$(cat "$FAKE_APP_LEFT_FILE")"; [[ "$left" -gt 0 ]] || exit 1
  echo $(( left - 1 )) > "$FAKE_APP_LEFT_FILE"
fi
echo "$FAKE_APP_PID"
SH
chmod +x "$F/lsof"
cat > "$F/run-cmux.sh" <<'SH'
set -euo pipefail
BACKEND=cmux; BACKEND_NAME=cmux; ORCA_CLI=orca; CMUX_CLI=cmux; TMUX_CLI=tmux; TMUX_SESSION=""; OWNER_REPO=o/r; ROOT=/tmp; MAIN_WT=/tmp; BASE_BRANCH=main; BRANCH_PREFIX=issue-; AGENT=claude; SKILL_PREFIX=/
AGENT_RESTART_CMD=claude; TERMINAL_RETRY=2; TERMINAL_RETRY_SEC=0; IDLE_POLL_SEC=0; SEND_ACCEPT_SEC=2; WORKTREE_DIR=""; WORKTREE_SETUP_CMD=""
TERMINAL_UNRESPONSIVE_SEC=600; TERMINAL_UNRESPONSIVE_LOG_SEC=60; REACH_STATE_DIR="$PWD/term"; rm -rf "$REACH_STATE_DIR"; mkdir -p "$REACH_STATE_DIR"
unset CMUX_SOCKET_PATH   # cmux 터미널 안에서 돌리면 잡혀 있다 — 소켓 경로는 가짜 socket-status 에서 받는다
# 로그는 파일에도 남긴다 — 서브셸에서 부른 대기의 줄도 보이게
LOGGED=""; : > "$PWD/log"; log() { LOGGED+="$*"$'\n'; printf '%s\n' "$*" >> "$PWD/log"; }; die() { echo "die: $*" >&2; exit 1; }
# FAKE_CLOCK 이 있으면 date +%s 는 그 파일의 값이다(가짜 cmux 가 앞당긴다)
date() { if [[ "${1:-}" == +%s && -n "${FAKE_CLOCK:-}" ]]; then cat "$FAKE_CLOCK"; else command date "$@"; fi; }
source "$1"
export FAKE_SCREEN_FILE="$PWD/screen" FAKE_LC_FILE="$PWD/lc"
send_case() {   # $1 lifecycle 차례(줄마다 한 번), $2 FAKE_PASTE_SHOWS, $3 FAKE_PASTE_RC → "종료 코드|남은 lifecycle 첫 줄"
  local rc=0; printf '%s\n' $1 > "$FAKE_LC_FILE"; echo "[Opus 5.5 | Max]" > "$FAKE_SCREEN_FILE"
  FAKE_PASTE_SHOWS="$2" FAKE_PASTE_RC="$3" cmux_send s1 "고쳐라" || rc=$?
  echo "$rc|$(head -n 1 "$FAKE_LC_FILE")"
}
[[ "$(send_case "idle idle running idle" 0 0)" == "0|idle" ]] || die "send: idle → running 에서 수락으로 돌아오지 않음(또는 running 을 지나쳐 더 읽음): $(send_case "idle idle running idle" 0 0)"
[[ "$(send_case idle 0 0)" == 1\|* ]] || die "send: 끝까지 idle·화면 그대로인데 수락으로 봄(묵은 idle, #251)"
[[ "$(send_case idle 1 0)" == 0\|* ]] || die "send: 끝까지 idle 이지만 프롬프트가 화면에 찍혔는데 비0"
[[ "$(send_case "none idle" 0 0)" == "0|idle" ]] || die "send: lifecycle 빈 값인데 기다림: $(send_case "none idle" 0 0)"
[[ "$(send_case running 0 1)" == 1\|* ]] || die "send: paste 가 거부됐는데 0"
unset FAKE_SCREEN_FILE FAKE_LC_FILE
export FAKE_LC=idle FAKE_SCREEN=ok; cmux_wait_idle s1 1000 || die "idle 인데 wait_idle 이 0 이 아님"
export FAKE_LC=none FAKE_SCREEN=ok; rc=0; cmux_wait_idle s1 0 || rc=$?; [[ $rc -eq 1 ]] || die "lifecycle 빈 값·화면 읽힘인데 1(계속 기다림)이 아님: $rc"
[[ "$LOGGED" == *"keep waiting"* ]] || die "화면이 읽히는데 안내 로그가 없다"
export FAKE_LC=none FAKE_SCREEN=gone; rc=0; cmux_wait_idle s1 60000 || rc=$?; [[ $rc -eq 3 ]] || die "lifecycle 빈 값·화면도 못 읽는데 3 이 아님: $rc"
# #61: 앱이 멈춰 소켓이 거절해도 앱 프로세스가 소켓을 쥐고 있으면 기다린다 — TERMINAL_RETRY(2) 바퀴보다 긴 다섯 바퀴(rpc·read-screen 열 번)
# 거절 뒤 회복하면 회복 뒤의 lifecycle(idle)대로 0. 응답 없음 줄과 회복 줄이 남는다
export FAKE_LC=idle FAKE_SCREEN=ok FAKE_APP_PID=4242 FAKE_DOWN_FILE="$PWD/down"; echo 10 > "$FAKE_DOWN_FILE"; : > log
rc=0; cmux_wait_idle s1 60000 || rc=$?; [[ $rc -eq 0 ]] || die "앱 프로세스가 있는데 소켓 거절 다섯 바퀴 뒤 회복한 대기가 0 이 아님: $rc"
grep -q '^warn terminal s1: cannot reach the cmux app, but its process is running' log || die "응답 없음 줄이 없다: $(cat log)"
grep -q '^ok terminal s1: the cmux app is responding again' log || die "회복 줄이 없다: $(cat log)"
# 원인마다 — $1 앱에 닿지 못할 rpc·read-screen 호출 수, 나머지는 환경(VAR=값) → "종료 코드|멈춤 사유 구절(terminal_lost_why)". 로그는 log 파일
reach_case() {
  local rc=0; rm -rf "$REACH_STATE_DIR"/*; : > log; echo "$1" > "$PWD/down"; shift
  ( unset FAKE_APP_PID FAKE_DOWN_ERR; export FAKE_LC=idle FAKE_SCREEN=ok FAKE_DOWN_FILE="$PWD/down" "$@"; cmux_wait_idle s1 60000 ) || rc=$?
  echo "$rc|$(terminal_lost_why s1)"
}
out="$(reach_case 100)"; [[ "$out" == "3|the cmux app is not running" ]] || die "소켓을 쥔 프로세스가 없는데: $out (기대 3|the cmux app is not running)"
! grep -q 'its process is running' log || die "앱 프로세스가 없는데 응답 없음으로 기다렸다: $(cat log)"
[[ "$(cat down)" == 96 ]] || die "앱이 없을 때 TERMINAL_RETRY(2) 바퀴(rpc·read-screen 네 번)에 3 이 아님: 남은 거절 $(cat down) (기대 96)"
# 응답 없음 중에 앱 프로세스가 사라지면(세 바퀴 뒤) 앱 없음으로 TERMINAL_RETRY 바퀴 뒤 3
echo 3 > "$PWD/appleft"; out="$(reach_case 100 FAKE_APP_PID=4242 FAKE_APP_LEFT_FILE="$PWD/appleft")"
[[ "$out" == "3|the cmux app is not running" ]] && grep -q 'its process is running' log && [[ "$(cat down)" == 90 ]] \
  || die "응답 없음 중 앱이 사라진 경우: $out, 남은 거절 $(cat down) (기대 3|the cmux app is not running, 90): $(cat log)"
out="$(reach_case 100 FAKE_APP_PID=4242 FAKE_SOCK=/tmp/gone.sock 'FAKE_DOWN_ERR=Error: Socket not found at /tmp/fake-cmux.sock')"
[[ "$out" == "3|the cmux app is not running" ]] || die "소켓 파일이 없는데: $out (기대 3|the cmux app is not running)"
out="$(reach_case 0 FAKE_LC=none FAKE_SCREEN=gone FAKE_APP_PID=4242)"; [[ "$out" == "3|the terminal no longer exists" ]] || die "앱이 응답하고 서피스만 없는데: $out (기대 3|the terminal no longer exists)"
! grep -q 'its process is running' log || die "서피스가 없는데(not_found) 응답 없음으로 기다렸다: $(cat log)"
# 소켓 경로: CMUX_SOCKET_PATH 가 있으면 그 값을 본다(socket-status 는 그 변수를 따르지 않는다)
out="$(reach_case 6 FAKE_APP_PID=4242 FAKE_SOCK=/tmp/other.sock CMUX_SOCKET_PATH=/tmp/other.sock)"; [[ "$out" == 0\|* ]] || die "CMUX_SOCKET_PATH 의 소켓을 쥔 앱이 있는데: $out"
# 응답 없음의 상한(TERMINAL_UNRESPONSIVE_SEC=100)은 경과 시간이다. 대기 함수는 20초마다 돌아오고(1) 호출마다 서브셸이라도 시작 시각이 이어져
# 다섯 번째 호출에서 3 — 호출 하나가 15초씩 걸리는 가짜 시계로 1030 에 시작, 1150 에 120초. 60초마다 경과 줄
rm -rf "$REACH_STATE_DIR"/*; : > log; echo 1000 > "$PWD/down"; echo 1000 > "$PWD/clock"; rcs=""
for _ in 1 2 3 4 5 6; do
  rc=0; ( export FAKE_LC=idle FAKE_SCREEN=ok FAKE_APP_PID=4242 FAKE_DOWN_FILE="$PWD/down" FAKE_CLOCK="$PWD/clock" FAKE_DOWN_TICK=15 TERMINAL_UNRESPONSIVE_SEC=100
          cmux_wait_idle s1 20000 ) || rc=$?
  rcs+="$rc "; [[ $rc -eq 1 ]] || break
done
[[ "$rcs" == "1 1 1 1 3 " ]] || die "응답 없음 상한까지 나눠 부른 대기의 종료 코드: $rcs (기대 1 1 1 1 3)"
[[ "$(terminal_lost_why s1)" == "the cmux app has not responded for 120s, though its process is still running" ]] || die "응답 없음 상한의 사유: $(terminal_lost_why s1)"
[[ "$(grep -c '^warn terminal s1: cannot reach the cmux app, but its process is running' log)" == 1 \
   && "$(grep -c '^warn terminal s1: the cmux app has not responded for 60s (waiting up to 100s)$' log)" == 1 && "$(grep -c '^ok ' log)" == 0 ]] \
  || die "응답 없음 줄(시작 한 번, 60초마다 경과)이 다르다: $(cat log)"
# 대기 하나(PR·수리·수습 판정)를 시작할 때 reach_reset 으로 지우면 앞 대기의 응답 없음을 이어 세지 않는다 — 위 120초 뒤라도 상한 안(1)이고 새로 알린다
reach_reset s1; : > log; rc=0
( export FAKE_LC=idle FAKE_SCREEN=ok FAKE_APP_PID=4242 FAKE_DOWN_FILE="$PWD/down" FAKE_CLOCK="$PWD/clock" FAKE_DOWN_TICK=15 TERMINAL_UNRESPONSIVE_SEC=100
  cmux_wait_idle s1 20000 ) || rc=$?
[[ $rc -eq 1 && "$(terminal_lost_why s1)" == "the terminal could not be read" ]] && grep -q 'cannot reach the cmux app, but its process is running' log \
  || die "reach_reset 뒤에도 앞 응답 없음을 이어 셈: $rc $(terminal_lost_why s1) $(cat log)"
# TERMINAL_RETRY 를 늘려도(4) 앱이 없으면 3 에 닿는다 — 연달아 실패하는 동안은 호출의 상한(20초, 한 바퀴 30초)에서 돌아오지 않는다.
# 돌아오면 횟수가 0 부터라 다시는 3 에 닿지 못한다
rm -rf "$REACH_STATE_DIR"/*; echo 1000 > "$PWD/down"; echo 1000 > "$PWD/clock"; rcs=""
for _ in 1 2 3 4 5 6; do
  rc=0; ( unset FAKE_APP_PID; export FAKE_LC=idle FAKE_SCREEN=ok FAKE_DOWN_FILE="$PWD/down" FAKE_CLOCK="$PWD/clock" FAKE_DOWN_TICK=15 TERMINAL_RETRY=4
          cmux_wait_idle s1 20000 ) || rc=$?
  rcs+="$rc "; [[ $rc -eq 1 ]] || break
done
[[ "$rcs" == "3 " && "$(terminal_lost_why s1)" == "the cmux app is not running" ]] || die "TERMINAL_RETRY=4 에서 앱이 없는데 3 에 닿지 않음: $rcs $(terminal_lost_why s1)"
# #63: workspace create 가 응답 타임아웃으로 실패해도 요청은 앱에 닿아 있어, 앱이 풀리면 워크스페이스를 만든다. 워크트리(git)는 이 자리 밖이라
# 디렉터리만 만든다
loop_worktree_add() { WT_PATH="$PWD/wts/${2:-issue-$1}"; WT_BRANCH="${2:-issue-$1}"; mkdir -p "$WT_PATH"; }
# $1 workspace create 의 차례(호출마다 한 단어), $2 미리 있던 워크스페이스(JSON 배열), 나머지는 환경(VAR=값), CASE_DOWN 은 시작 때 앱이 멈춰
# 있는 호출 수 → "종료 코드|WT|HANDLE|create 횟수". die 문장은 err, 로그는 log
create_case() {
  local rc=0 seq="$1" pre="$2"; shift 2
  rm -rf "$REACH_STATE_DIR"/* wts got; : > log; : > creates; printf '%s\n' $seq > create; printf '%s' "$pre" > ws; echo "${CASE_DOWN:-0}" > down
  ( unset FAKE_APP_PID FAKE_DOWN_ERR FAKE_CLOCK
    export FAKE_WS_FILE="$PWD/ws" FAKE_CREATE_FILE="$PWD/create" FAKE_CREATES="$PWD/creates" FAKE_DOWN_FILE="$PWD/down" "$@"
    WT=""; HANDLE=""; cmux_worktree_create 7 "고쳐라" 2> err; echo "$WT|$HANDLE" > got ) || rc=$?
  echo "$rc|$(cat got 2>/dev/null || echo '|')|$(wc -l < creates | tr -d ' ')"
}
CREATE_NOTE="The worker may keep running outside the loop and open or update a PR — check for one before you rerun (the loop does not take over an open PR)."
# 앱 프로세스가 없으면 지금처럼 멈춘다 — 사유에 CLI 문구, 워크스페이스가 생겼을 수 있다는 안내
out="$(create_case none '[]' FAKE_FREEZE=100 'FAKE_DOWN_ERR=Error: Socket not found at /tmp/fake-cmux.sock')"
[[ "$out" == "1|||1" ]] || die "앱이 없을 때 workspace create 실패: $out (기대 1|||1): $(cat err)"
[[ "$(cat err)" == "die: #7: cmux workspace create failed (Error: Command timed out) and the cmux app is not running. The cmux app may still create the issue-7 workspace — the worktree is still on disk. $CREATE_NOTE" ]] \
  || die "앱이 없을 때 workspace create 실패의 사유: $(cat err)"
# 타임아웃으로 실패했지만 앱이 세 번의 호출 동안 멈췄다 풀리며 워크스페이스를 만들었다 — 기다렸다 그것을 이어받는다(다시 만들지 않는다)
out="$(create_case made '[]' FAKE_APP_PID=4242 FAKE_FREEZE=3)"
[[ "$out" == "0|ws-new-1|sf-ws-new-1|1" ]] || die "앱이 늦게 만든 워크스페이스를 이어받지 않음: $out (기대 0|ws-new-1|sf-ws-new-1|1): $(cat err) $(cat log)"
grep -q '^warn #7: cmux workspace create failed (Error: Command timed out) — checking whether the cmux app created issue-7 anyway$' log \
  && grep -q '^warn workspace issue-7: cannot reach the cmux app, but its process is running' log \
  && grep -q '^ok workspace issue-7: the cmux app is responding again' log \
  && grep -q '^warn #7: the cmux app created workspace ws-new-1 (issue-7) after all — taking it over$' log \
  || die "이어받기의 로그 줄이 다르다: $(cat log)"
# 실패했고 앱이 풀린 뒤에도 워크스페이스가 없다 — 요청이 앱에 닿지 않았으니 한 번 더 만든다
out="$(create_case "none ok" '[]' FAKE_APP_PID=4242 FAKE_FREEZE=2)"
[[ "$out" == "0|ws-new-2|sf-ws-new-2|2" ]] || die "아무것도 만들지 않은 실패 뒤 다시 만들지 않음: $out (기대 0|ws-new-2|sf-ws-new-2|2): $(cat err) $(cat log)"
grep -q '^warn #7: no new issue-7 workspace in cmux — the request did not reach the app; creating it once more$' log || die "다시 만드는 줄이 없다: $(cat log)"
# 조사용으로 남겨 둔 같은 이름·같은 경로의 옛 워크스페이스는 새것으로 잡지 않는다 — 만들기 전 목록에 있었다
out="$(create_case "none ok" "[{\"id\":\"ws-old\",\"custom_title\":\"issue-7\",\"current_directory\":\"$PWD/wts/issue-7\"}]" FAKE_APP_PID=4242)"
[[ "$out" == "0|ws-new-2|sf-ws-new-2|2" ]] || die "같은 이름의 옛 워크스페이스를 이어받음: $out (기대 0|ws-new-2|sf-ws-new-2|2): $(cat err) $(cat log)"
# 앱이 TERMINAL_UNRESPONSIVE_SEC(100)를 넘게 응답하지 않으면 멈춘다 — 호출 하나가 15초씩 걸리는 가짜 시계로 1030 에 응답 없음이 시작되어 1135 에 105초
echo 1000 > clock
out="$(create_case made '[]' FAKE_APP_PID=4242 FAKE_FREEZE=1000 FAKE_CLOCK="$PWD/clock" FAKE_DOWN_TICK=15 TERMINAL_UNRESPONSIVE_SEC=100)"
[[ "$out" == "1|||1" ]] || die "앱이 상한을 넘게 멈췄을 때: $out (기대 1|||1): $(cat err)"
[[ "$(cat err)" == "die: #7: cmux workspace create failed (Error: Command timed out) and the cmux app has not responded for 105s, though its process is still running. The cmux app may still create the issue-7 workspace — the worktree is still on disk. $CREATE_NOTE" ]] \
  || die "앱이 상한을 넘게 멈췄을 때의 사유: $(cat err)"
grep -q '^warn workspace issue-7: the cmux app has not responded for 60s (waiting up to 100s)$' log || die "응답 없음 경과 줄이 없다: $(cat log)"
# 앱은 답하는데 두 번 다 실패(인자 오류 등) — 세 번째는 없고, 기다리지 않으며, 사유에 CLI 문구가 실린다
out="$(create_case "bad bad" '[]' FAKE_APP_PID=4242)"
[[ "$out" == "1|||2" && "$(cat err)" == "die: #7: cmux workspace create failed twice (Error: invalid_params: unknown flag)" ]] \
  || die "앱이 답하는데 두 번 실패: $out $(cat err)"
! grep -q 'cannot reach' log || die "앱이 답하는데 응답 없음으로 기다렸다: $(cat log)"
# 늦게 생긴 워크스페이스에서 터미널을 찾지 못하면 빈 핸들로 가지 않고 멈춘다 — 워커는 그 워크스페이스에서 돌 수 있다
out="$(create_case made '[]' FAKE_APP_PID=4242 FAKE_NO_SURFACE=1)"
[[ "$out" == "1|||1" && "$(cat err)" == "die: #7: the cmux app created workspace ws-new-1 (issue-7) after the request failed, but listed no terminal in it. $CREATE_NOTE" ]] \
  || die "이어받을 워크스페이스에 터미널이 없을 때: $out $(cat err)"
# 만들기 전 목록을 읽을 때 이미 앱이 멈춰 있으면 응답을 기다렸다 만든다
out="$(CASE_DOWN=2 create_case ok '[]' FAKE_APP_PID=4242)"
[[ "$out" == "0|ws-new-1|sf-ws-new-1|1" ]] && grep -q '^ok workspace issue-7: the cmux app is responding again' log \
  || die "만들기 전 앱이 멈춘 경우: $out $(cat err) $(cat log)"
# 앱이 답했는데 목록 모양이 아니면 만들지 않고 멈춘다 — 만들기 전 목록 없이 만들면 옛 워크스페이스와 새것을 가를 수 없다
out="$(create_case ok '[]' FAKE_APP_PID=4242 FAKE_LIST_BAD=1)"
[[ "$out" == "1|||0" && "$(cat err)" == "die: #7: cannot list cmux workspaces before creating issue-7: cmux workspace list gave an unexpected response (OK)" ]] \
  || die "목록 모양이 아닌 응답: $out $(cat err)"
# 실패 뒤 이름은 같지만 다른 경로의 새 워크스페이스가 있으면 이어받지도 다시 만들지도 않는다 — 다시 만들면 워커 둘이 뜰 수 있다
out="$(create_case "elsewhere ok" '[]' FAKE_APP_PID=4242)"
[[ "$out" == "1|||1" && "$(cat err)" == "die: #7: cmux workspace create failed (Error: Command timed out), and the cmux app then created workspaces named issue-7 that the loop does not take over (it takes over exactly one, in $PWD/wts/issue-7): ws-new-1 (/elsewhere). $CREATE_NOTE" ]] \
  || die "다른 경로의 같은 이름 워크스페이스: $out $(cat err)"
# 목록을 읽은 뒤 터미널을 찾는 사이 앱이 다시 멈춰도 기다렸다 이어받는다
echo 2 > lpsdown
out="$(create_case made '[]' FAKE_APP_PID=4242 FAKE_FREEZE=1 FAKE_LPS_DOWN_FILE="$PWD/lpsdown")"
[[ "$out" == "0|ws-new-1|sf-ws-new-1|1" && "$(grep -c 'cannot reach the cmux app, but its process is running' log)" == 2 ]] \
  || die "터미널을 찾는 사이 앱이 다시 멈춤: $out $(cat err) $(cat log)"
echo ok
SH
(cd "$F" && PATH="$F:$PATH" bash run-cmux.sh "$F/backend.sh" >/dev/null) || fail "cmux 백엔드 wait_idle·send 가짜 호출 실패"
echo "ok  cmux 백엔드 wait_idle 세 경우, send 다섯 경우, 화면도 못 읽을 때의 원인(앱 응답 없음은 기다림 — #61), workspace create 실패 뒤 늦게 생긴 워크스페이스 이어받기·한 번 다시 만들기(#63)"

# 에이전트 프리셋: AGENT 가 기동 명령·배너·모델 정규식·스킬 접두사의 기본값을 정하고, 준 값이 이긴다. 프롬프트에는 특정 에이전트의 이름·도구가 없다
A="$T/agent"; mkdir -p "$A"
sed -n '/^# ----- 에이전트 프리셋 -----/,/^# ----- 에이전트 프리셋 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh" > "$A/preset.sh"
grep -q 'case "\$AGENT" in' "$A/preset.sh" || fail "에이전트 프리셋 블록을 찾지 못함"
preset() { AGENT="$1" bash -c 'set -euo pipefail; source "$0"; printf "%s\n%s\n%s\n%s\n%s\n%s\n%s\n" "$AGENT_RESTART_CMD" "$AGENT_BANNER_REGEX" "$MODEL_REGEX" "$SKILL_PREFIX" "$USAGE_LIMIT_REGEX" "$PERMISSION_PROMPT_REGEX" "$BACKGROUND_WAIT_REGEX"' "$A/preset.sh"; }
out="$(preset claude)"; [[ "$(sed -n 1p <<<"$out")" == "claude --dangerously-skip-permissions" && "$(sed -n 4p <<<"$out")" == "/" ]] || fail "claude 프리셋이 다름: $out"
printf '[Opus 5.5 | Max]\n' | grep -oE "$(sed -n 3p <<<"$out")" | grep -qx 'Opus 5.5' || fail "claude MODEL_REGEX 가 Opus 5.5 를 못 뽑음"
out="$(preset codex)"; [[ "$(sed -n 1p <<<"$out")" == "codex --dangerously-bypass-approvals-and-sandbox" && "$(sed -n 4p <<<"$out")" == '$' ]] || fail "codex 프리셋이 다름: $out"
printf '>_ OpenAI Codex (v0.58.0)\nmodel: gpt-5.1-codex-max   /model to change\n' | grep -Eq "$(sed -n 2p <<<"$out")" || fail "codex 배너 정규식이 기동 화면에 안 맞음"
printf 'codex --dangerously-bypass-approvals-and-sandbox "$(cat /tmp/p)"\n' | grep -Eq "$(sed -n 2p <<<"$out")" && fail "codex 배너 정규식이 셸에 찍힌 기동 명령에도 맞음(배너 오판)"
printf 'model: gpt-5.1-codex-max.\n' | grep -oE "$(sed -n 3p <<<"$out")" | grep -qx 'gpt-5.1-codex-max' || fail "codex MODEL_REGEX 가 모델명을 못 뽑음"
out="$(AGENT_RESTART_CMD='codex --yolo' SKILL_PREFIX=/ preset codex)"; [[ "$(sed -n 1p <<<"$out")" == "codex --yolo" && "$(sed -n 4p <<<"$out")" == "/" ]] || fail "loop.env 값이 프리셋을 이기지 않음: $out"
out="$(preset bogus)"; [[ -z "$(sed -n 1p <<<"$out")" && -z "$(sed -n 2p <<<"$out")" && "$(sed -n 4p <<<"$out")" == "/" ]] || fail "모르는 AGENT 에 프리셋이 생김: $out"
# #57: 프리셋의 정규식은 bash 가 만든 값으로 본다 — 기본값("${VAR:-…}")에 } 가 있으면 bash 가 첫 } 에서 끊어 값이 깨진다(0.9.25 의 한도 정규식이
# "{0,2 limit}" 이 되어 BSD grep 이 rc=2). 프리셋의 정규식이 모두 grep -E 로 컴파일되는지 본다. GNU grep 은 깨진 { 를 글자로 읽어 조용하므로
# claude 한도 정규식은 값 자체도 비교한다(화면 사례는 아래 화면 분류 검사가 같은 평가 값으로 돈다)
for ag in claude codex; do
  out="$(USAGE_LIMIT_REGEX= PERMISSION_PROMPT_REGEX= BACKGROUND_WAIT_REGEX= preset "$ag")"
  for i in 2 3 5 6 7; do
    re="$(sed -n "${i}p" <<<"$out")"; [[ -n "$re" ]] || continue
    rc=0; grep -E -- "$re" </dev/null >/dev/null 2>&1 || rc=$?; [[ $rc -le 1 ]] || fail "$ag 프리셋 ${i}번째 줄의 정규식이 grep -E 에서 오류(rc=$rc): $re"
  done
done
out="$(USAGE_LIMIT_REGEX= PERMISSION_PROMPT_REGEX= BACKGROUND_WAIT_REGEX= preset claude)"
[[ "$(sed -n 5p <<<"$out")" == 'usage limit reached|(weekly|[0-9]+-hour) limit reached|(hit|reached) your( [a-z0-9-]+)?( [a-z0-9-]+)? limit' \
  && "$(sed -n 6p <<<"$out")" == 'Do you want to proceed\?' && "$(sed -n 7p <<<"$out")" == '[0-9]+ shells? still running' ]] \
  || fail "claude 프리셋의 화면 분류 정규식이 다름(bash 가 기본값을 끊었나): $(sed -n '5,7p' <<<"$out")"
# #69: 백그라운드 대기 문구는 claude 만 — codex·그 외는 빈 값(감지 안 함), 준 값이 이긴다
for ag in codex bogus; do [[ -z "$(BACKGROUND_WAIT_REGEX= preset "$ag" | sed -n 7p)" ]] || fail "$ag 프리셋에 BACKGROUND_WAIT_REGEX 기본값이 있음"; done
for ag in claude codex; do [[ "$(BACKGROUND_WAIT_REGEX='jobs? running' preset "$ag" | sed -n 7p)" == 'jobs? running' ]] || fail "$ag: 준 BACKGROUND_WAIT_REGEX 가 프리셋을 이기지 않음"; done
grep -q 'AGENT=\${AGENT} has no preset' "$KIT/files/scripts/ticket-loop.sh" || fail "모르는 AGENT 를 시작 때 멈추는 검사가 없음"
# 워커 모델(#50): --model·AGENT_MODEL 이 기동 명령 뒤에 프리셋의 모델 인자로 붙는다. Orca·인자 프리셋이 없는 AGENT 는 시작 때 종료 코드 2
{ cat "$A/preset.sh"; sed -n '/^while \[\[ \$# -gt 0 \]\]; do$/,/^done$/p; /^# ----- 워커 모델 -----/,/^# ----- 워커 모델 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh"; } > "$A/model.sh"
grep -q -- '--model) ' "$A/model.sh" && grep -q 'AGENT_MODEL_FLAG \$(printf %q' "$A/model.sh" || fail "옵션 파싱·워커 모델 블록을 찾지 못함"
model() { local agent="$1" backend="$2"; shift 2
  AGENT="$agent" BACKEND="$backend" bash -c 'set -euo pipefail; AGENT_MODEL="${AGENT_MODEL:-}"; TICKETS=(); f="$1"; shift; source "$f"; printf "%s\n" "$AGENT_RESTART_CMD"' _ "$A/model.sh" "$@" 2>&1; }
out="$(model claude tmux --model opus)"; [[ "$out" == "claude --dangerously-skip-permissions --model opus" ]] || fail "claude --model 이 기동 명령에 안 붙음: $out"
out="$(model codex cmux --model gpt-5.1-codex-max)"; [[ "$out" == "codex --dangerously-bypass-approvals-and-sandbox --model gpt-5.1-codex-max" ]] || fail "codex --model 이 기동 명령에 안 붙음: $out"
out="$(AGENT_MODEL=sonnet model claude tmux)"; [[ "$out" == *" --model sonnet" ]] || fail "AGENT_MODEL 이 기동 명령에 안 붙음: $out"
out="$(AGENT_MODEL=sonnet model claude tmux --model opus)"; [[ "$out" == *" --model opus" && "$out" != *sonnet* ]] || fail "--model 이 AGENT_MODEL 을 이기지 않음: $out"
out="$(model claude tmux)"; [[ "$out" == "claude --dangerously-skip-permissions" ]] || fail "모델을 안 줬는데 기동 명령이 바뀜: $out"
out="$(model claude tmux --model 'claude-opus-5-5[1m]')"; eval "set -- $out"; [[ "${!#}" == 'claude-opus-5-5[1m]' ]] || fail "모델 이름이 셸에서 한 낱말로 남지 않음: $out"
out="$(model claude orca --model opus)" && fail "Orca 에서 --model 을 받음: $out"; [[ "$out" == *"not supported on the Orca backend"* ]] || fail "Orca --model 거절 문구가 다름: $out"
out="$(model claude orca)"; [[ "$out" == "claude --dangerously-skip-permissions" ]] || fail "모델 없이 Orca 가 멈춤: $out"
out="$(AGENT_RESTART_CMD=my-agent model bogus tmux --model x)" && fail "모델 인자 프리셋이 없는 AGENT 에서 --model 을 받음: $out"; [[ "$out" == *"Set AGENT_MODEL_FLAG"* ]] || fail "AGENT_MODEL_FLAG 안내가 없음: $out"
out="$(AGENT_RESTART_CMD=my-agent AGENT_MODEL_FLAG=-m model bogus tmux --model x)"; [[ "$out" == "my-agent -m x" ]] || fail "AGENT_MODEL_FLAG 가 안 쓰임: $out"
for bad in "--model" "--model --dry-run" "--model ''"; do
  out="$(eval "model claude tmux $bad")" && fail "값 없는 $bad 를 받음: $out"; [[ "$out" == *"--model needs a model name"* ]] || fail "$bad 안내가 다름: $out"
done
echo "ok  워커 모델 — --model·AGENT_MODEL, Orca·인자 프리셋 없는 AGENT 거절, 값 없는 --model"
# 워커 effort(#85): --effort·AGENT_EFFORT 가 모델과 같은 꼴로 기동 명령 뒤에 붙는다. codex 는 인자 꼴을 실측하지 못해 AGENT_EFFORT_FLAG 가 비어 있다
{ cat "$A/model.sh"; sed -n '/^# ----- 워커 effort -----/,/^# ----- 워커 effort 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh"; } > "$A/effort.sh"
effort() { local agent="$1" backend="$2"; shift 2
  AGENT="$agent" BACKEND="$backend" bash -c 'set -euo pipefail; AGENT_MODEL=""; AGENT_EFFORT="${AGENT_EFFORT:-}"; REVIEW_EFFORT="${REVIEW_EFFORT:-}"; TICKETS=(); f="$1"; shift; source "$f"; printf "%s\n" "$AGENT_RESTART_CMD"' _ "$A/effort.sh" "$@" 2>&1; }
base="claude --dangerously-skip-permissions"
out="$(effort claude tmux --effort medium)"; [[ "$out" == "$base --effort medium" ]] || fail "#85: --effort 가 기동 명령에 안 붙음: $out"
out="$(AGENT_EFFORT=low effort claude cmux)"; [[ "$out" == "$base --effort low" ]] || fail "#85: AGENT_EFFORT 가 기동 명령에 안 붙음: $out"
out="$(AGENT_EFFORT=low effort claude tmux --effort medium)"; [[ "$out" == "$base --effort medium" ]] || fail "#85: --effort 가 AGENT_EFFORT 를 이기지 않음: $out"
out="$(effort claude tmux --model opus --effort 'odd value')"; [[ "$out" == "$base --model opus --effort odd\\ value" ]] || fail "#85: 모델과 함께 준 effort 를 그대로 넘기지 않음: $out"
for be in tmux orca; do out="$(effort claude "$be")"; [[ "$out" == "$base" ]] || fail "#85: effort 를 안 줬는데 기동 명령이 바뀜($be): $out"; done
rc=0; out="$(effort claude orca --effort medium)" || rc=$?; [[ $rc -eq 2 && "$out" == *"not supported on the Orca backend"*"'--effort medium'"* ]] || fail "#85: Orca 의 --effort 거절(rc=$rc): $out"
rc=0; out="$(effort codex orca --effort medium)" || rc=$?; [[ $rc -eq 2 && "$out" == *"not supported on the Orca backend"* && "$out" != *"'--effort medium'"* ]] || fail "#85: 인자를 모르는 codex 에 Orca 의 --effort 인자를 안내함(rc=$rc): $out"
rc=0; out="$(effort codex tmux --effort medium)" || rc=$?; [[ $rc -eq 2 && "$out" == *"AGENT=codex has no effort argument preset"*"AGENT_EFFORT_FLAG"* ]] || fail "#85: 인자 프리셋이 없는 codex 의 --effort 거절(rc=$rc): $out"
out="$(AGENT_EFFORT_FLAG=--think effort codex tmux --effort medium)"; [[ "$out" == "codex --dangerously-bypass-approvals-and-sandbox --think medium" ]] || fail "#85: AGENT_EFFORT_FLAG 가 안 쓰임: $out"
for bad in "--effort" "--effort --dry-run" "--effort ''"; do
  rc=0; out="$(eval "effort claude tmux $bad")" || rc=$?; [[ $rc -eq 2 && "$out" == *"--effort needs a level"* ]] || fail "#85: 값 없는 $bad(rc=$rc): $out"
done
# 리뷰 effort(#85): Agent 도구의 effort 는 Claude Code 의 것이라 다른 AGENT 면 시작 때 멈춘다. 프롬프트로 전하므로 기동 명령은 그대로고 Orca 에서도 받는다
for be in tmux cmux orca; do out="$(effort claude "$be" --review-effort high)" || true; [[ "$out" == "$base" ]] || fail "#85: --review-effort 를 받지 않거나 기동 명령을 바꿈($be): $out"; done
for ag in codex my-agent; do
  rc=0; out="$(AGENT_RESTART_CMD=x effort "$ag" tmux --review-effort high)" || rc=$?; [[ $rc -eq 2 && "$out" == *"--review-effort / REVIEW_EFFORT needs AGENT=claude"* ]] || fail "#85: AGENT=$ag 의 --review-effort 거절(rc=$rc): $out"
  rc=0; out="$(AGENT_RESTART_CMD=x REVIEW_EFFORT=high effort "$ag" tmux)" || rc=$?; [[ $rc -eq 2 ]] || fail "#85: AGENT=$ag 의 REVIEW_EFFORT 거절(rc=$rc): $out"
done
for bad in "--review-effort" "--review-effort --dry-run" "--review-effort ''"; do
  rc=0; out="$(eval "effort claude tmux $bad")" || rc=$?; [[ $rc -eq 2 && "$out" == *"--review-effort needs a level"* ]] || fail "#85: 값 없는 $bad(rc=$rc): $out"
done
for v in AGENT_EFFORT AGENT_EFFORT_FLAG REVIEW_EFFORT; do
  grep -q "^#   ${v} " "$KIT/files/scripts/ticket-loop.sh" || fail "루프 스크립트 머리의 환경변수 목록에 ${v} 가 없음"
  grep -q "<tr><td><code>${v}</code>" <(sed '/<h3>D\./,$d' "$KIT/docs/guide.html") || fail "docs/guide.html 의 변수 표에 ${v} 가 없음"
  for f in docs/loop.md docs/loop.ko.md; do grep -qw "$v" "$KIT/$f" || fail "$f 에 ${v} 가 없음"; done
done
for o in --effort --review-effort; do
  grep -q "^#   ticket-loop.sh ${o} " "$KIT/files/scripts/ticket-loop.sh" && grep -q "<tr><td><code>${o} " "$KIT/docs/guide.html" || fail "--help 의 사용법이나 가이드의 옵션 표에 ${o} 가 없음"
done
echo "ok  워커 effort — --effort·AGENT_EFFORT, Orca·인자 프리셋 없는 AGENT 거절, 값 없는 --effort(#85)"
# 워커 커넥터(#86): AGENT=claude 면 그 컴퓨터의 claude.ai 커넥터를 끄는 환경변수가 다 정해진 기동 명령(loop.env 로 덮어쓴 것·모델 인자까지) 앞에 붙는다.
# 셸이 받을 기동 줄을 가짜 에이전트로 실제로 돌려, 에이전트가 받은 환경변수·인자·프롬프트를 본다
{ cat "$A/effort.sh"; sed -n '/^# ----- 워커 커넥터 -----/,/^# ----- 워커 커넥터 끝 -----/p; /^agent_launch_cmd() {/p' "$KIT/files/scripts/ticket-loop.sh"; } > "$A/connectors.sh"
mkdir -p "$A/bin"; printf '%s' '프롬프트 "따옴표" `백틱`' > "$A/prompt.txt"
for b in claude codex my-agent; do printf '#!/bin/bash\nprintf "%%s|" "$(basename "$0")" "${ENABLE_CLAUDEAI_MCP_SERVERS-unset}" "$@"\n' > "$A/bin/$b"; chmod +x "$A/bin/$b"; done
launch_line() { local agent="$1" connectors="$2"; shift 2   # $1 AGENT, $2 AGENT_CONNECTORS, 나머지는 루프의 인자 → 워커 터미널의 셸에 들어갈 줄
  AGENT="$agent" BACKEND="${BE:-tmux}" AGENT_CONNECTORS="$connectors" bash -c 'set -euo pipefail; AGENT_MODEL="${AGENT_MODEL:-}"; AGENT_EFFORT=""; REVIEW_EFFORT=""; TICKETS=(); f="$1" p="$2"; shift 2; source "$f"; agent_launch_cmd "$p"' _ "$A/connectors.sh" "$A/prompt.txt" "$@"; }
launched() { env -u ENABLE_CLAUDEAI_MCP_SERVERS PATH="$A/bin:$PATH" sh -c "$(launch_line "$@")" 2>&1; }   # 그 줄로 뜬 에이전트가 받은 것
P="$(cat "$A/prompt.txt")"
out="$(launched claude 0)"; [[ "$out" == "claude|false|--dangerously-skip-permissions|$P|" ]] || fail "#86: claude 워커가 커넥터를 끈 채 뜨지 않음: $out"
out="$(launched claude 0 --effort medium --model opus)"; [[ "$out" == "claude|false|--dangerously-skip-permissions|--model|opus|--effort|medium|$P|" ]] || fail "#86: 모델·effort 인자와 함께 커넥터를 끄지 않음: $out"
out="$(AGENT_RESTART_CMD='FOO=1 my-agent --x' launched claude 0)" && [[ "$out" == "my-agent|false|--x|$P|" ]] || fail "#86: 덮어쓴 기동 명령에서 커넥터를 끄지 않음: $out"
out="$(BE=orca launched claude 0)"; [[ "$out" == "claude|false|"* ]] || fail "#86: Orca 에서 다시 띄우는 명령이 커넥터를 끄지 않음: $out"
# 기동 줄은 워커 터미널의 셸이 읽는다 — claude 가 alias 뿐인 컴퓨터와, `cd … && claude`·`exec claude`·`VAR=~/… claude` 로 덮어쓴 저장소에서도 끈 채 뜬다.
# `env …` 를 앞에 붙이면 넷 다 어긋났다(alias·exec 는 못 부르고, cd 에만 걸리고, zsh 는 env 뒤의 ~ 를 풀지 않는다). zsh 가 있으면 zsh 로도 본다
mkdir -p "$A/term/bin" "$A/term/sub"
printf '#!/bin/bash\nprintf "%%s|" "${ENABLE_CLAUDEAI_MCP_SERVERS-unset}" "${PWD##*/}" "${CLAUDE_CONFIG_DIR-}" "$1"\n' > "$A/term/bin/claude"; chmod +x "$A/term/bin/claude"
in_term() {  # $1 셸, $2 그 셸의 PATH, $3 기동 줄 앞에 칠 줄, $4 AGENT_RESTART_CMD(비우면 프리셋) → 에이전트가 받은 커넥터 환경변수|디렉터리|설정 디렉터리|첫 인자
  local flags=(-f); [[ "$1" != bash ]] || flags=(--norc -O expand_aliases)
  printf '%s\n' "$3" "$(AGENT_RESTART_CMD="$4" launch_line claude 0)" > "$A/term/typed"
  (cd "$A/term" && env -u ENABLE_CLAUDEAI_MCP_SERVERS -u CLAUDE_CONFIG_DIR HOME=/h PATH="$2" "$(command -v "$1")" "${flags[@]}" typed 2>&1) || true; }
tshells=(bash); ! command -v zsh >/dev/null 2>&1 || tshells+=(zsh)
for sh in "${tshells[@]}"; do
  out="$(in_term "$sh" /usr/bin:/bin "alias claude='$A/term/bin/claude'" '')"; [[ "$out" == "false|term||--dangerously-skip-permissions|" ]] || fail "#86: claude 가 alias 뿐이면 커넥터를 끈 채 뜨지 않음($sh): $out"
  out="$(in_term "$sh" "$A/term/bin:/usr/bin:/bin" '' 'cd sub && claude --x')"; [[ "$out" == "false|sub||--x|" ]] || fail "#86: 'cd … && claude' 로 덮어쓴 기동 명령($sh): $out"
  out="$(in_term "$sh" "$A/term/bin:/usr/bin:/bin" '' 'exec claude --x')"; [[ "$out" == "false|term||--x|" ]] || fail "#86: 'exec claude' 로 덮어쓴 기동 명령($sh): $out"
  out="$(in_term "$sh" "$A/term/bin:/usr/bin:/bin" '' 'CLAUDE_CONFIG_DIR=~/.x claude --x')"; [[ "$out" == "false|term|/h/.x|--x|" ]] || fail "#86: '~' 가 든 환경변수로 시작하는 기동 명령($sh): $out"
done
out="$(launched claude 1)"; [[ "$out" == "claude|unset|--dangerously-skip-permissions|$P|" ]] || fail "#86: AGENT_CONNECTORS=1 인데 기동 명령이 바뀜: $out"
for c in 0 1; do
  out="$(launched codex "$c")"; [[ "$out" == "codex|unset|--dangerously-bypass-approvals-and-sandbox|$P|" ]] || fail "#86: codex 기동 명령이 바뀜(AGENT_CONNECTORS=$c): $out"
done
out="$(AGENT_RESTART_CMD=my-agent launched bogus 0)"; [[ "$out" == "my-agent|unset|$P|" ]] || fail "#86: claude 가 아닌 AGENT 의 기동 명령이 바뀜: $out"
for ag in claude codex; do for v in 2 yes false; do
  rc=0; out="$(cd "$T" && AGENT="$ag" AGENT_CONNECTORS="$v" bash scripts/ticket-loop.sh --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 2 && "$out" == "AGENT_CONNECTORS must be 0 or 1 (got '$v')" ]] || fail "#86: AGENT=$ag AGENT_CONNECTORS=$v 인데 시작함(rc=$rc): $out"
done; done
grep -q '^#   AGENT_CONNECTORS ' "$KIT/files/scripts/ticket-loop.sh" || fail "루프 스크립트 머리의 환경변수 목록에 AGENT_CONNECTORS 가 없음"
for f in docs/loop.md docs/loop.ko.md; do grep -qF 'AGENT_CONNECTORS="${AGENT_CONNECTORS:-1}"' "$KIT/$f" && grep -q 'connectors: left on at first launch' "$KIT/$f" || fail "$f 에 AGENT_CONNECTORS 로 커넥터를 켜는 법이나 Orca 의 첫 기동이 없음"; done
grep -q '<tr><td><code>AGENT_CONNECTORS</code>' <(sed '/<h3>D\./,$d' "$KIT/docs/guide.html") || fail "docs/guide.html 의 변수 표에 AGENT_CONNECTORS 가 없음"
echo "ok  워커 커넥터 — 기동 명령(#86)"
sed -n '/^worker_prompt() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$A/prompt.sh"
wp() { ROOT="$A" WORKER_RULES_FILE="rules.md" SKILL_PREFIX="$1" REVIEW_EFFORT="${2:-}" bash -c 'set -euo pipefail; source "$0"; worker_prompt 12' "$A/prompt.sh"; }
out="$(wp '$')"; [[ "$out" == '$implement 12 — '* ]] || fail "codex 워커 프롬프트가 \$implement 로 시작하지 않음: $out"
out="$(wp /)"; [[ "$out" == '/implement 12 — '* ]] || fail "claude 워커 프롬프트가 /implement 로 시작하지 않음: $out"
grep -q 'rules.md 규칙도 따라라' <<<"$out" && fail "규칙 파일이 없는데 프롬프트에 규칙 문장이 있음"
: > "$A/rules.md"; out="$(wp /)"; grep -q 'rules.md 규칙도 따라라' <<<"$out" || fail "규칙 파일이 있는데 프롬프트에 규칙 문장이 없음"
# 리뷰 effort(#85) — 주면 리뷰어 서브에이전트의 effort 를 정하는 문장 하나가 끝에 붙고, 안 주면 프롬프트가 그대로다. 플래그가 REVIEW_EFFORT 를 이긴다
plain="$(wp /)"; out="$(wp / high)"; [[ "$out" == "$plain"*ticket-review*서브에이전트*"Agent 도구의 effort 인자에 high 값"* && "$out" != *$'\n'* ]] || fail "#85: 리뷰 effort 문장이 워커 프롬프트 끝에 한 줄로 붙지 않음: $out"
[[ "$plain" != *effort* ]] || fail "#85: 리뷰 effort 를 안 줬는데 프롬프트에 문장이 있음: $plain"
out="$(AGENT=claude BACKEND=orca REVIEW_EFFORT=low bash -c 'set -euo pipefail; AGENT_MODEL=""; AGENT_EFFORT=""; TICKETS=(); ROOT=/nowhere; WORKER_RULES_FILE=x; f="$1" p="$2"; shift 2; source "$f"; source "$p"; worker_prompt 12' _ "$A/effort.sh" "$A/prompt.sh" --review-effort high)" || true
[[ "$out" == *"effort 인자에 high 값"* && "$out" != *"effort 인자에 low"* ]] || fail "#85: --review-effort 가 REVIEW_EFFORT 를 이기지 않음: $out"
grep -qiE 'claude|codex|AskUserQuestion' "$A/prompt.sh" && fail "워커 프롬프트에 특정 에이전트의 이름·도구가 있음"
grep -E 'repair "\$\{handle\}"' "$KIT/files/scripts/ticket-loop.sh" | grep -qiE 'claude|codex|AskUserQuestion' && fail "수리 프롬프트에 특정 에이전트의 이름·도구가 있음"
echo "ok  에이전트 프리셋(claude·codex)·중립 프롬프트"

# 스펙 이슈 자동 닫기: 가짜 gh 로 세 경우 — 하위 이슈가 모두 닫힘(닫는다), 하나 열림(안 닫는다), 하위 이슈 없음(안 닫는다)
S="$T/spec"; mkdir -p "$S"
cat > "$S/gh" <<'SH'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  "issue view "*"--json state"*) echo OPEN ;;
  "api "*"/sub_issues"*) cat "$SUBS" ;;
  "issue close "*) exit "${CLOSE_RC:-0}" ;;
esac
SH
chmod +x "$S/gh"
sed -n '/^close_spec_if_done() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$S/fn.sh"
sed -n '/^suggest_retro() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" >> "$S/fn.sh"
sed -n '/^spec_logs() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" >> "$S/fn.sh"
grep -q 'gh issue close' "$S/fn.sh" && grep -q '/retro' "$S/fn.sh" && grep -q '^spec_logs() {' "$S/fn.sh" || fail "close_spec_if_done·suggest_retro·spec_logs 를 찾지 못함"
spec_case() {  # $1 하위 이슈 JSON, $2 기대(closed|kept)
  local out
  printf '%s' "$1" > "$S/subs.json"; : > "$S/gh.log"
  out="$(cd "$S" && PATH="$S:$PATH" GH_LOG="$S/gh.log" SUBS="$S/subs.json" OWNER_REPO=o/r bash -c 'set -euo pipefail; log() { echo "$*"; }; source fn.sh; close_spec_if_done 40; echo "CLOSED=${CLOSED_SPECS:-}"')" || fail "close_spec_if_done 실패($2)"
  if [[ "$2" == closed ]]; then grep -q '^issue close 40 ' "$S/gh.log" && grep -q 'spec #40: all 2 sub-issues closed' <<<"$out" && grep -q '^CLOSED= 40$' <<<"$out" || fail "모두 닫힌 스펙을 닫지 않았거나 CLOSED_SPECS 에 적지 않음: $out"
  else ! grep -q '^issue close' "$S/gh.log" || fail "닫으면 안 되는 스펙($2)을 닫음"; fi
}
spec_case '[{"number":41,"state":"closed"},{"number":42,"state":"closed"}]' closed
spec_case '[{"number":41,"state":"closed"},{"number":42,"state":"open"}]' kept
spec_case '[]' kept
(cd "$S" && PATH="$S:$PATH" GH_LOG="$S/gh.log" SUBS="$S/subs.json" bash -c 'set -euo pipefail; source fn.sh; log() { :; }; close_spec_if_done ""; close_spec_if_done 0') || fail "빈 스펙 번호에서 실패"
grep -c 'close_spec_if_done "' "$KIT/files/scripts/ticket-loop.sh" | grep -qx 4 || fail "close_spec_if_done 호출이 네 곳(티켓 뒤·루프 밖 병합 정리(#67)·티켓 없음·정상 종료)이 아니다"
echo "ok  스펙 이슈 자동 닫기"

# 회고 안내: 끝난 스펙이 있을 때만, 권고 문구로, 리포트가 있으면 경로·없으면 뽑는 방법, retro 스킬이 없으면 그 사실 — 아무것도 실행하지 않는다
mkdir -p "$S/reports" "$S/.claude/skills/retro"; : > "$S/reports/spec-40.html"
retro_case() {  # $1 CLOSED_SPECS, $2 REPORT_DIR, $3 ROOT → 출력
  (cd "$S" && CLOSED_SPECS="$1" REPORT_DIR="$2" ROOT="$3" LOG_FILE=".ticket-loop/loop-0101.log" bash -c 'set -euo pipefail; log() { echo "$*"; }; source fn.sh; suggest_retro')
}
out="$(retro_case " 40" "reports" "$S")" || fail "suggest_retro 실패"
grep -q '^spec #40 complete. If you like, review this batch with /retro' <<<"$out" && grep -q 'report reports/spec-40.html' <<<"$out" && grep -q 'loop-0101.log' <<<"$out" || fail "회고 안내 문구가 다름: $out"
! grep -q -iE 'must|required|mandatory' <<<"$out" || fail "회고 안내가 강제 어조: $out"
out="$(retro_case " 40 41" "reports" "$S")" || fail "suggest_retro(둘) 실패"
[[ "$(grep -c '^spec #' <<<"$out")" == 2 ]] && grep -q 'can be generated with ticket-loop.sh --parent 41' <<<"$out" || fail "리포트 없는 스펙 안내가 다름: $out"
out="$(retro_case " 40" "reports" "$T/nowhere")" || fail "suggest_retro(스킬 없음) 실패"
grep -q '/retro (not in this repository yet' <<<"$out" || fail "retro 스킬이 없을 때 안내가 다름: $out"
out="$(retro_case "" "reports" "$S")" || fail "suggest_retro(빈) 실패"
[[ -z "$out" ]] || fail "끝난 스펙이 없는데 회고 안내가 나옴: $out"
# REPORT_DECISIONS_HEADING(#25): 리포트를 쓴 스펙(PARENT)이면 그 목록의 건수를 안내에 붙인다. 다른 스펙·제목 없음·건수 없음이면 그대로
out="$(cd "$S" && CLOSED_SPECS=" 40" REPORT_DIR=reports ROOT="$S" LOG_FILE=".ticket-loop/loop-0101.log" PARENT=40 REPORT_DECISIONS_HEADING="사람 확인 필요" REPORT_DECISIONS=2 bash -c 'set -euo pipefail; log() { echo "$*"; }; source fn.sh; suggest_retro')" || fail "suggest_retro(사람 확인 필요) 실패"
grep -qF "report reports/spec-40.html (its '사람 확인 필요' list collects 2 PRs for a human), and the 'remaining decisions'" <<<"$out" || fail "회고 안내에 사람 확인 필요 건수가 없음: $out"
out="$(cd "$S" && CLOSED_SPECS=" 40" REPORT_DIR=reports ROOT="$S" LOG_FILE=".ticket-loop/loop-0101.log" PARENT=41 REPORT_DECISIONS_HEADING="사람 확인 필요" REPORT_DECISIONS=1 bash -c 'set -euo pipefail; log() { echo "$*"; }; source fn.sh; suggest_retro')" || fail "suggest_retro(다른 스펙) 실패"
! grep -q 'for a human' <<<"$out" || fail "리포트를 쓰지 않은 스펙의 안내에 건수가 붙음: $out"
grep -c -E '^suggest_retro$|; suggest_retro; ' "$KIT/files/scripts/ticket-loop.sh" | grep -qx 2 || fail "suggest_retro 호출이 두 곳(티켓 없음·정상 종료)이 아니다"
# 멈췄다가 다른 날 이어 간 스펙: 그 스펙 기록이 지나간 로그를 모두 적는다 — 기록의 log(0.9.7부터), log 없는 지난 기록은 loop-*.log 의
# 머리줄(=== #N)로 찾고, 지워진 로그와 다른 스펙의 로그는 빼고, 이번 실행의 로그는 늘 넣는다. 0.9.6까지는 이번 실행의 로그만 적었다
mkdir -p "$S/.ticket-loop"
printf '[2026-12-30 21:07:40] === #41 T01: 하나 ===\n' > "$S/.ticket-loop/loop-1230.log"
printf '[2026-12-31 09:00:00] === #39 다른 스펙 ===\n' > "$S/.ticket-loop/loop-1231.log"
printf 'x\n' > "$S/.ticket-loop/loop-1229.log"
printf '%s\n' '{"spec":40,"issue":41,"result":"merged"}' 'not json' "{\"spec\":40,\"issue\":42,\"result\":\"stopped\",\"log\":\"$S/.ticket-loop/loop-1229.log\"}" \
  '{"spec":39,"issue":39,"result":"merged","log":".ticket-loop/loop-1231.log"}' '{"spec":40,"issue":43,"result":"merged","log":".ticket-loop/loop-gone.log"}' \
  '{"spec":40,"issue":44,"result":"merged","log":".ticket-loop/loop-1229.log"}' > "$S/recs.jsonl"   # 41 은 log 없는 지난 기록(머리줄로 loop-1230), 42·44 는 절대·상대 경로가 같은 파일
out="$(cd "$S" && CLOSED_SPECS=" 40" REPORT_DIR=reports ROOT="$S" LOG_FILE=".ticket-loop/loop-0101.log" RECORDS_FILE="$S/recs.jsonl" bash -c 'set -euo pipefail; log() { echo "$*"; }; source fn.sh; suggest_retro')" || fail "suggest_retro(여러 로그) 실패"
grep -qF 'material to read: logs .ticket-loop/loop-1230.log, .ticket-loop/loop-1229.log, .ticket-loop/loop-0101.log, report reports/spec-40.html' <<<"$out" \
  || fail "이어 간 스펙의 회고 안내가 지난 실행의 로그를 다 적지 않음: $out"
out="$(cd "$S" && CLOSED_SPECS=" 40" REPORT_DIR=reports ROOT="$S" LOG_FILE=/dev/null RECORDS_FILE="$S/recs.jsonl" bash -c 'set -euo pipefail; log() { echo "$*"; }; source fn.sh; suggest_retro')" || fail "suggest_retro(로그 끔) 실패"
grep -qF 'material to read: log (none — logging is off), report' <<<"$out" || fail "로그를 끈 실행의 회고 안내가 다름: $out"
echo "ok  회고 안내(이어 간 스펙은 지난 실행의 로그까지)"

# 리포트 자동 열기 — 가짜 open·xdg-open으로 세 경우를 본다: REPORT_OPEN=0 → 안 연다, SSH 세션 → 안 연다, 켬 → 연다
O="$T/open"; mkdir -p "$O"
for b in open xdg-open; do printf '#!/bin/bash\necho "%s $*" >> "$OPEN_LOG"\n' "$b" > "$O/$b"; chmod +x "$O/$b"; done
sed -n '/^open_report() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$O/fn.sh"
grep -q 'xdg-open' "$O/fn.sh" || fail "open_report 를 찾지 못함"
open_case() {  # $1 환경 설정(bash 문장), $2 기대(opened|skipped)
  : > "$O/open.log"
  (cd "$O" && env -u SSH_CONNECTION -u SSH_TTY PATH="$O:$PATH" OPEN_LOG="$O/open.log" DISPLAY=:0 \
     bash -c "set -euo pipefail; REPORT_OPEN=1; $1; source fn.sh; open_report /x/spec-7.html") || fail "open_report 실패($2)"
  if [[ "$2" == opened ]]; then grep -q ' /x/spec-7.html$' "$O/open.log" || fail "리포트를 열지 않음"
  else [[ ! -s "$O/open.log" ]] || fail "열면 안 되는 경우($1)에 열음"; fi
}
open_case 'REPORT_OPEN=0' skipped
open_case 'export SSH_CONNECTION="1.2.3.4 1 5.6.7.8 22"' skipped
open_case ':' opened
grep -q '^    open_report "\$out"$' "$KIT/files/scripts/ticket-loop.sh" || fail "리포트 생성 성공 분기에서 open_report 를 부르지 않는다"
echo "ok  리포트 자동 열기"

# 터미널 로그 색: 색을 켜면 단계별로 감싸고 메시지는 맨글자, 색을 끄면 전과 같은 "[시각] 메시지", 파일 쪽 strip_ansi 는 SGR 만 지운다
G="$T/logcolor"; mkdir -p "$G"
sed -n '/^# 터미널 색 — /,/^dim_lines() /p' "$KIT/files/scripts/ticket-loop.sh" > "$G/fn.sh"
grep -q '^strip_ansi() {' "$G/fn.sh" && grep -q '^log() {' "$G/fn.sh" && grep -q '^dim_lines() ' "$G/fn.sh" || fail "색 로그 함수(strip_ansi·log·dim_lines)를 찾지 못함"
logc() { (cd "$G" && DRY_RUN=1 LOG_FILE=/dev/null bash -c 'set -euo pipefail; source fn.sh; '"$1" 2>&1 | LC_ALL=C sed $'s/\e/<ESC>/g'); }
out="$(logc 'log ok "x"; log "y"; log warn')" || fail "파이프에서 log 실패"
[[ "$out" == "[20"*"] x"$'\n'"[20"*"] y"$'\n'"[20"*"] warn" ]] && [[ "$out" != *"<ESC>"* ]] || fail "파이프(색 없음)에서 log 출력이 전과 다르다: $out"
paint='C_RESET=$'"'"'\e[0m'"'"'; C_DIM=$'"'"'\e[2m'"'"'; C_TITLE=t; C_STEP=s; C_OK=o; C_WARN=w; C_ERR=e; '
out="$(logc "$paint"'log title "T"; log step "S"; log ok "O"; log warn "W"; log err "E"; log "P"; log ok; printf "a\nb" | dim_lines; printf "1\n" | dim_lines "  #"')" || fail "색을 켠 log 실패"
[[ "$out" == $'\n'"<ESC>[2m[20"*"]<ESC>[0m tT<ESC>[0m"$'\n'"<ESC>[2m[20"*"]<ESC>[0m sS<ESC>[0m"$'\n'*"]<ESC>[0m oO<ESC>[0m"$'\n'*"]<ESC>[0m wW<ESC>[0m"$'\n'*"]<ESC>[0m eE<ESC>[0m"$'\n'*"]<ESC>[0m P"$'\n'*"]<ESC>[0m ok"$'\n'"<ESC>[2m  a<ESC>[0m"$'\n'"<ESC>[2m  b<ESC>[0m"$'\n'"<ESC>[2m  #1<ESC>[0m" ]] \
  || fail "색을 켠 log 의 단계별 감싸기가 다르다: $out"
out="$(cd "$G" && printf '\e[2m[t]\e[0m \e[1;35m=== #1 ===\e[0m\n\e[2J keep \e[m x\e[1;31mY\nno newline' | DRY_RUN=1 LOG_FILE=/dev/null bash -c 'set -euo pipefail; source fn.sh; strip_ansi' | LC_ALL=C sed $'s/\e/<ESC>/g')" || fail "strip_ansi 실패"
[[ "$out" == "[t] === #1 ==="$'\n'"<ESC>[2J keep  xY"$'\n'"no newline" ]] || fail "strip_ansi 가 SGR 만 지우지 않는다: $out"
grep -q 'exec 2> >(tee >(strip_ansi >> "$LOG_FILE") >&2)' "$KIT/files/scripts/ticket-loop.sh" || fail "색을 켤 때 로그 파일 쪽에 strip_ansi 가 없음"
echo "ok  터미널 로그 색"

# 키트 머리줄: 실행 맨 앞 "━━ ticket-loop-kit <버전> (<커밋 7자>) ━━…"(56칸, 앞에 빈 줄). 버전은 설치기가 쓴 kit.json, 없거나 못 읽으면 unknown.
# 색을 켜면 C_BANNER(256색 주황)로 감싸고, 끄면 맨글자. 메인의 첫 출력이고 Slack 시작 알림에도 버전이 붙는다
out="$(logc 'kit_banner "ticket-loop-kit 1.2.3 (abc1234)"')" || fail "kit_banner 실패"
[[ "$out" == $'\n'"━━ ticket-loop-kit 1.2.3 (abc1234) ━━━━━━━━━━━━━━━━━━━━━" ]] || fail "머리줄(색 없음)이 다르다: $out"
out="$(logc "kit_banner \"ticket-loop-kit $(printf 'x%.0s' {1..60})\"")" || fail "긴 머리줄 실패"
[[ "$out" == *"x ━━━" ]] || fail "머리줄이 폭을 넘으면 꼬리 ━ 세 개를 남겨야 한다: $out"
out="$(logc "$paint"'C_BANNER=b; kit_banner "ticket-loop-kit 1.2.3"')" || fail "색을 켠 kit_banner 실패"
[[ "$out" == $'\n'"b━━ ticket-loop-kit 1.2.3 ━━━━"*"━<ESC>[0m" ]] || fail "머리줄을 C_BANNER 로 감싸지 않는다: $out"
grep -qF 'C_BANNER=$'"'"'\e[1;38;5;208m'"'"'' "$KIT/files/scripts/ticket-loop.sh" || fail "C_BANNER 가 256색 주황(1;38;5;208)이 아니다"
K="$G/kitver"; mkdir -p "$K/full/.ticket-loop" "$K/nocommit/.ticket-loop" "$K/broken/.ticket-loop" "$K/none"
echo '{"version":"1.2.3","commit":"abcdef0123456789"}' > "$K/full/.ticket-loop/kit.json"
echo '{"version":"1.2.3"}' > "$K/nocommit/.ticket-loop/kit.json"
echo 'not json' > "$K/broken/.ticket-loop/kit.json"
[[ "$(logc "ROOT=$K/full; kit_version")" == "1.2.3 (abcdef0)" ]] || fail "kit_version(버전·커밋): $(logc "ROOT=$K/full; kit_version")"
[[ "$(logc "ROOT=$K/nocommit; kit_version")" == "1.2.3" ]] || fail "kit_version(커밋 없음): $(logc "ROOT=$K/nocommit; kit_version")"
[[ "$(logc "ROOT=$K/broken; kit_version")" == "unknown" && "$(logc "ROOT=$K/none; kit_version")" == "unknown" ]] || fail "kit.json 이 깨졌거나 없으면 unknown 이어야 한다"
[[ "$(logc "ROOT=$T; kit_version")" == "$(cat "$KIT/VERSION") ($(git -C "$KIT" rev-parse HEAD | cut -c1-7))" ]] || fail "install.sh 가 쓴 kit.json 을 읽지 못함: $(logc "ROOT=$T; kit_version")"
grep -A2 '^# ---------- 메인 ----------$' "$KIT/files/scripts/ticket-loop.sh" | tail -n 1 | grep -qx 'KIT_VERSION="$(kit_version)"' \
  && grep -A1 '^kit_banner "ticket-loop-kit ${KIT_VERSION}"$' "$KIT/files/scripts/ticket-loop.sh" | tail -n 1 | grep -qx 'backend_check' \
  || fail "머리줄이 메인의 첫 출력(backend_check 앞)이 아니다"
grep -F 'slack_post "Ticket loop started"' "$KIT/files/scripts/ticket-loop.sh" | grep -qF ' · kit ${KIT_VERSION}' || fail "Slack 시작 알림에 키트 버전이 없다"
echo "ok  키트 머리줄"

# 병합 뒤 검증 로그 경로: LOG_FILE 이 상대 경로여도 post-merge-N.log 는 저장소 루트 쪽 .ticket-loop/ 에 생기고, 실패 꼬리가 비지 않는다.
# 2026-10-15 rental-portal #101 실측 — 리다이렉트가 cd "$wt" 뒤 서브셸에서 열려 로그가 검증 워크트리 안에 생기고 tail 은 "No such file" 이었다.
# 실제 git 저장소(origin 역할 bare + 메인 체크아웃)와 검증 워크트리를 만들어 run_post_merge 를 그대로 부른다(GitHub·백엔드 없이)
P="$(cd "$T" && pwd -P)/postmerge"; mkdir -p "$P"   # git rev-parse 가 돌려주는 실제 경로(macOS 의 /private/var)와 맞춘다
git -C "$P" init -q --bare origin.git
git clone -q "$P/origin.git" "$P/repo" 2>/dev/null; git -C "$P/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; git -C "$P/repo" push -q origin HEAD:main 2>/dev/null
sed -n '/^# ---------- 병합 뒤 검증 ----------/,/^# ---------- 티켓 기록 · 스펙 리포트 ----------/p' "$KIT/files/scripts/ticket-loop.sh" > "$P/fn.sh"
grep -q '^run_post_merge() {' "$P/fn.sh" || fail "run_post_merge 를 찾지 못함"
sed -n '/^abs_path() /p' "$KIT/files/scripts/ticket-loop.sh" >> "$P/fn.sh"
sed -n '/^bg_wait() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" >> "$P/fn.sh"   # 검증 명령은 bg_wait 로 돈다
sed -n '/^PH_NAME=/p; /^phase() {/,/^}/p; /^limit_wait_sec() /p' "$KIT/files/scripts/ticket-loop.sh" >> "$P/fn.sh"   # 검증 명령이 도는 시간을 센다
grep -q '^abs_path() ' "$P/fn.sh" && grep -q '^bg_wait() ' "$P/fn.sh" && grep -q '^phase() {' "$P/fn.sh" || fail "abs_path·bg_wait·phase 를 찾지 못함"
postmerge_case() {  # $1 POST_MERGE_CMD, $2 LOG_FILE(상대), $3 기대(pass|fail), [$4 POST_MERGE_RETRY_CMD, $5 source 뒤 덧붙일 설정] → 출력(stderr 포함)
  rm -f "$P/repo/.ticket-loop/post-merge-7-retry.log"
  (cd "$P/repo" && POST_MERGE_CMD="$1" LOG_FILE="$2" POST_MERGE_WORKTREE="$P/wt" EXPECT="$3" POST_MERGE_RETRY_CMD="${4:-}" EXTRA="${5:-}" FN="$P/fn.sh" bash -c '
    set -euo pipefail
    ROOT="$(git rev-parse --show-toplevel)"; MAIN_WT="$ROOT"; OWNER_REPO=o/r; BASE_BRANCH=main; POST_MERGE_COPY=""; POST_MERGE_KEEP=""; POST_MERGE_PORT=""; PORT_WAIT_SEC=0
    log() { shift; echo "$*"; }; dim_lines() { local l; while IFS= read -r l; do echo "  $l"; done; }; fmt_epoch() { echo "$1"; }
    post_merge_flaky_record() { echo "FLAKY_RECORD $*"; }   # 알림 블록의 것 — 아래 알림 검사에서 따로 본다
    source "$FN"
    eval "$EXTRA"
    LOG_FILE="$(abs_path "$LOG_FILE")"
    rc=0; run_post_merge 7 || rc=$?
    [[ "$EXPECT" == pass && $rc -eq 0 || "$EXPECT" == fail && $rc -eq 1 ]] || { echo "rc=$rc"; exit 9; }
    echo "POST_MERGE_LOG=$POST_MERGE_LOG"; echo "POST_MERGE_RETRY_LOG=$POST_MERGE_RETRY_LOG"; echo "POST_MERGE_RESULT=$POST_MERGE_RESULT"; echo "PH=${PH_NAME}|${PH_POST}"' 2>&1)
}
out="$(postmerge_case 'echo hello-from-post-merge; exit 1' '.ticket-loop/loop-0101.log' fail)" || fail "run_post_merge(실패) 가 1 로 끝나지 않음: $out"
[[ -f "$P/repo/.ticket-loop/post-merge-7.log" ]] || fail "post-merge 로그가 저장소 루트 쪽 .ticket-loop/ 에 없다 (ls: $(ls -R "$P/wt/.ticket-loop" 2>/dev/null))"
[[ ! -e "$P/wt/.ticket-loop" ]] || fail "post-merge 로그가 검증 워크트리 안에 생겼다(0.8.4 이하의 버그)"
grep -q '^  hello-from-post-merge$' <<<"$out" || fail "실패 꼬리가 비었다: $out"
! grep -q 'No such file' <<<"$out" || fail "꼬리 tail 이 파일을 못 찾았다: $out"
grep -q "post-merge check started ($P/wt, log $P/repo/.ticket-loop/post-merge-7.log)" <<<"$out" || fail "시작 줄의 로그 경로가 실제 위치(절대 경로)가 아니다: $out"
grep -q "^POST_MERGE_LOG=$P/repo/.ticket-loop/post-merge-7.log$" <<<"$out" || fail "POST_MERGE_LOG(die 가 찍는 경로)가 절대 경로가 아니다: $out"
grep -q '^POST_MERGE_RESULT=failed in [0-9]*s$' <<<"$out" && grep -q '^POST_MERGE_RETRY_LOG=$' <<<"$out" || fail "재실행 설정이 없으면 결과는 전처럼 'failed in Ns' 여야 한다: $out"
! grep -q 'retrying\|FLAKY_RECORD' <<<"$out" && [[ ! -e "$P/repo/.ticket-loop/post-merge-7-retry.log" ]] || fail "재실행 설정이 없는데 재실행했다: $out"
out="$(postmerge_case 'exit 0' 'sub/dir/loop.log' pass)" || fail "run_post_merge(통과) 실패: $out"
[[ -f "$P/repo/sub/dir/post-merge-7.log" ]] || fail "LOG_FILE 을 다른 상대 디렉터리로 줘도 저장소 루트 기준이어야 한다"
grep -q 'post-merge check passed in [0-9]*s' <<<"$out" || fail "통과 줄이 없음: $out"
grep -q 'log (${POST_MERGE_LOG})' "$KIT/files/scripts/ticket-loop.sh" || fail "병합 뒤 검증 실패 die 줄에 로그 경로가 없다"
echo "ok  병합 뒤 검증 로그 경로(저장소 루트 기준·실패 꼬리)"

# 병합 뒤 검증 재실행(POST_MERGE_RETRY_CMD): 첫 실행이 실패하면 포트 대기를 다시 지나 같은 워크트리에서 딱 한 번, 첫 실행 로그 경로
# (POST_MERGE_FAILED_LOG)를 받아 돈다. 통과하면 0("passed on retry …")과 플레이크 기록, 실패하면 1. 2026-10-15 rental-portal #106 실측 —
# 44분 통합 테스트에서 병합과 무관한 테스트 하나가 시간 초과로 깨져 루프가 멈췄다
retry_cmd='grep -q "^first-run-output$" "$POST_MERGE_FAILED_LOG" && case "$POST_MERGE_FAILED_LOG" in /*) ;; *) exit 5 ;; esac && echo "retried in $(pwd -P)"'
out="$(postmerge_case 'echo first-run-output; exit 1' '.ticket-loop/loop-0101.log' pass "$retry_cmd")" || fail "재실행 통과인데 0 이 아님: $out"
grep -q '^POST_MERGE_RESULT=passed on retry in [0-9]*s (first run failed in [0-9]*s)$' <<<"$out" || fail "재실행 통과 결과 문자열이 다르다: $out"
[[ -f "$P/repo/.ticket-loop/post-merge-7-retry.log" ]] && grep -q "^POST_MERGE_RETRY_LOG=$P/repo/.ticket-loop/post-merge-7-retry.log$" <<<"$out" || fail "재실행 로그가 첫 실행 로그와 같은 디렉터리의 post-merge-7-retry.log 가 아니다: $out"
grep -qx "retried in $P/wt" "$P/repo/.ticket-loop/post-merge-7-retry.log" || fail "재실행이 검증 워크트리에서 첫 실행 로그(절대 경로)를 읽지 못함: $(cat "$P/repo/.ticket-loop/post-merge-7-retry.log")"
grep -q "^#7: retrying the post-merge check once (log $P/repo/.ticket-loop/post-merge-7-retry.log)$" <<<"$out" && grep -q 'post-merge check passed on retry in .* likely flaky' <<<"$out" || fail "재실행 시작·통과 줄이 없음: $out"
grep -q "^FLAKY_RECORD 7 $P/repo/.ticket-loop/post-merge-7.log $P/repo/.ticket-loop/post-merge-7-retry.log [0-9]* [0-9]*$" <<<"$out" || fail "재실행 통과인데 플레이크 기록을 부르지 않음: $out"
out="$(postmerge_case 'echo first-run-output; exit 1' '.ticket-loop/loop-0101.log' fail 'echo retry-output; exit 1')" || fail "재실행도 실패인데 1 이 아님: $out"
grep -q '^POST_MERGE_RESULT=failed on retry in [0-9]*s (first run failed in [0-9]*s)$' <<<"$out" && grep -q '^  retry-output$' <<<"$out" || fail "재실행 실패 결과·꼬리가 다르다: $out"
! grep -q 'FLAKY_RECORD' <<<"$out" || fail "재실행이 실패했는데 플레이크 기록을 부름: $out"
out="$(postmerge_case 'exit 0' '.ticket-loop/loop-0101.log' pass 'echo should-not-run')" || fail "첫 실행 통과(재실행 설정 있음) 실패: $out"
grep -q '^POST_MERGE_RESULT=passed in [0-9]*s$' <<<"$out" && [[ ! -e "$P/repo/.ticket-loop/post-merge-7-retry.log" ]] || fail "첫 실행이 통과했는데 재실행했다: $out"
# 재실행 전에도 포트 대기를 지난다: 첫 실행이 포트를 쥔 채 끝나면(가짜 port_in_use 가 busy 파일을 본다) PORT_WAIT_SEC=0 에서 재실행 없이 1
rm -f "$P/busy"
out="$(postmerge_case "touch '$P/busy'; exit 1" '.ticket-loop/loop-0101.log' fail 'echo should-not-run' "POST_MERGE_PORT=3999; port_in_use() { echo \"port-check \$1\"; [[ -e '$P/busy' ]]; }")" || fail "재실행 전 포트가 안 비는 경우 1 이 아님: $out"
[[ "$(grep -c '^port-check 3999$' <<<"$out")" -ge 2 ]] && grep -q 'port 3999 did not free up' <<<"$out" && [[ ! -e "$P/repo/.ticket-loop/post-merge-7-retry.log" ]] \
  || fail "재실행 전에 포트 대기를 지나지 않았거나, 포트가 안 비었는데 재실행했다: $out"
grep -q '^POST_MERGE_RETRY_LOG=$' <<<"$out" || fail "재실행을 못 돌렸으면 POST_MERGE_RETRY_LOG 는 비어야 한다(die 가 전 문구를 쓴다): $out"
rm -f "$P/busy"
grep -c '^  wait_post_merge_port "$n" || return 1$' "$KIT/files/scripts/ticket-loop.sh" | grep -qx 2 || fail "포트 대기 함수를 첫 실행·재실행 두 곳에서 부르지 않는다"
# 검증 명령을 돌리기 전에 끝나면(포트가 끝내 안 빔) 결과는 skipped 가 아니라 did not start
out="$(postmerge_case 'echo should-not-run' '.ticket-loop/loop-0101.log' fail '' "POST_MERGE_PORT=3999; port_in_use() { true; }; POST_MERGE_LOG=''; POST_MERGE_RETRY_LOG=''")" || fail "첫 실행 전 포트가 안 비는 경우 1 이 아님: $out"
grep -q '^POST_MERGE_RESULT=did not start$' <<<"$out" || fail "검증 명령 전에 끝났는데 결과가 did not start 가 아님: $out"
# 리포트의 병합 뒤 검증 시간(phase post)은 명령이 도는 동안만 센다 — 포트 대기는 빼고, 재실행은 더한다. 끝나면 단계를 닫는다
grep -q '^PH=|0$' <<<"$out" || fail "검증 명령을 돌리지 않았는데 병합 뒤 검증 시간이 0 이 아님: $out"
out="$(postmerge_case 'sleep 1; exit 1' '.ticket-loop/loop-0101.log' pass 'sleep 1')" || fail "재실행 통과(시간 세기) 실패: $out"
[[ "$(sed -n 's/^PH=|\([0-9]*\)$/\1/p' <<<"$out")" -ge 2 ]] || fail "병합 뒤 검증 시간이 첫 실행과 재실행을 더하지 않거나 단계를 닫지 않음: $out"
[[ "$(sed -n '/^run_post_merge() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" | grep -B1 '^  if bg_wait' | grep -c '^  phase post')" == 2 \
   && "$(sed -n '/^run_post_merge() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" | grep -A1 '^  if bg_wait' | grep -c '^    phase ""$')" == 2 ]] \
  || fail "병합 뒤 검증 명령 두 곳(첫 실행·재실행)을 phase post 로 감싸지 않음(포트 대기는 빼야 한다)"
# 병합 전에 멈춘 티켓의 기록에 post_merge=skipped 가 남지 않게: 티켓 시작 때는 비우고, 병합 뒤 검증을 하지 않기로 할 때만 skipped(0.9.6까지의 버그)
rt="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh")"
merge_at="$(grep -n 'if ! merge_pr "${pr}"; then' <<<"$rt" | cut -d: -f1)"
grep -qxF '  POST_MERGE_RESULT=""; POST_MERGE_LOG=""; POST_MERGE_RETRY_LOG=""; POST_MERGE_WHY=""; POST_MERGE_SPEC_COMPLETE=""' <<<"$rt" && ! grep -q 'POST_MERGE_RESULT="skipped"; ' "$KIT/files/scripts/ticket-loop.sh" \
  && [[ -n "$merge_at" && "$(grep -c 'POST_MERGE_RESULT="skipped"' <<<"$rt")" -ge 1 ]] \
  && [[ -z "$(grep -n 'POST_MERGE_RESULT="skipped"' <<<"$rt" | cut -d: -f1 | awk -v m="$merge_at" '$1 < m')" ]] \
  || fail "POST_MERGE_RESULT 를 티켓 시작 때 skipped 로 채운다(병합 전 멈춘 기록이 '검증 건너뜀'으로 남음)"
grep -qF 'first run ${POST_MERGE_LOG}, retry ${POST_MERGE_RETRY_LOG}' "$KIT/files/scripts/ticket-loop.sh" && grep -q 'If it looks like a flake, just rerun; otherwise rerun after a fix PR' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "재실행까지 실패한 die 줄에 두 로그 경로·문구가 없다"
grep -qF '${POST_MERGE_RETRY_CMD:+ (retry once on failure: ${POST_MERGE_RETRY_CMD})}' "$KIT/files/scripts/ticket-loop.sh" || fail "시작 줄에 재실행 설정을 보이지 않는다"
echo "ok  병합 뒤 검증 재실행(포트 대기·첫 실행 로그·딱 한 번·결과 문자열)"

# GitHub 조회 실패(#8): 조회 넷(blocked_by·sub_issue_count·open_pr_for·candidates)은 gh 가 실패하면 출력 없이 비0 이고 성공 출력은 전과 같다.
# pick_targets 는 목록 조회가 실패하면 비0, 후보 하나의 검사가 실패하면 그 티켓만 "could not check" 로 건너뛴다(다른 티켓은 고른다).
# 가짜 gh 는 FAIL_* 로 고른 조회만 502 로 끝낸다(issue list 는 호출 차례 LIST_FAIL_FROM~LIST_FAIL_TO 에서, 나머지는 all 또는 이슈 번호).
# 성공한 빈 응답(#22)은 호출 차례로 넣는다 — issue list 는 LIST_EMPTY_FROM~LIST_EMPTY_TO 에서 [], sub_issues 는 KIDS_EMPTY_FROM~KIDS_EMPTY_TO 에서 [].
# sub_issues 는 KIDS_OUT(상태·라벨이 든 객체 배열 — kids 헬퍼로 만든다), 스펙 이슈(PARENT)의 요약은 SPEC_SUMMARY("total completed").
# 메인 고리의 재시도·멈춤은 알림·멈춤 보고 검사 뒤에 같은 가짜 gh 로 본다
GF="$(cd "$T" && pwd -P)/ghfail"; mkdir -p "$GF/bin"
sed -n '/^# ---------- GitHub 조회 ----------/,/^# ---------- 백엔드 ----------/p' "$KIT/files/scripts/ticket-loop.sh" > "$GF/fn.sh"
for f in blocked_by sub_issue_count open_pr_for candidates pick_targets pick_next_targets spec_sub_issues spec_empty_list_check issue_title issue_facts given_ticket given_tickets_check; do grep -q "^${f}() " "$GF/fn.sh" || fail "GitHub 조회 절에 ${f} 가 없음"; done
cat > "$GF/bin/gh" <<'GH'
#!/usr/bin/env bash
[[ -z "${CALLS:-}" ]] || printf "%s\x1e" "$@" | jq -Rsc '{cmd: "gh", args: (split("\u001e")[:-1])}' >> "$CALLS"
boom() { echo "gh: HTTP 502: Bad Gateway (https://api.github.com/x)" >&2; exit 1; }
hit() { [[ "${!1:-}" == all || "${!1:-}" == "$2" ]]; }   # $1 FAIL_* 변수 이름(all 또는 이슈 번호), $2 이 호출의 이슈 번호
case "$1 ${2:-}" in
  "issue list") c=$(( $(cat "$GF/n" 2>/dev/null || echo 0) + 1 )); echo "$c" > "$GF/n"
                [[ $c -lt ${LIST_FAIL_FROM:-9999} || $c -gt ${LIST_FAIL_TO:-9999} ]] || boom
                [[ $c -lt ${LIST_EMPTY_FROM:-9999} || $c -gt ${LIST_EMPTY_TO:-9999} ]] || { echo '[]'; exit 0; }
                cat "$GF/issues.json" ;;
  "pr list")    [[ "${FAIL_PR:-0}" == 0 ]] || boom; cat "$GF/prs.json" ;;
  "issue view") echo "T$3" ;;
  "api "*) n="${2#repos/o/r/issues/}"; n="${n%%/*}"
    case "$2" in
      */dependencies/blocked_by) ! hit FAIL_BLOCKED "$n" || boom
                                 ! hit FAIL_BLOCKED_404 "$n" || { echo "gh: HTTP 404: Not Found (https://api.github.com/x)" >&2; exit 1; }
                                 printf '%b\n' "${BLOCKED_OUT:-0}" ;;
      */sub_issues) k=$(( $(cat "$GF/k" 2>/dev/null || echo 0) + 1 )); echo "$k" > "$GF/k"
                    [[ "${FAIL_KIDS:-0}" == 0 ]] || boom
                    [[ $k -lt ${KIDS_EMPTY_FROM:-9999} || $k -gt ${KIDS_EMPTY_TO:-9999} ]] || { echo '[]'; exit 0; }
                    printf '%s\n' "${KIDS_OUT:-[]}" ;;
      repos/o/r/issues/*) ! hit FAIL_SUBS "$n" || boom
                          if [[ "$*" == *@tsv* ]]; then   # issue_facts — 닫힌 번호는 CLOSED_IN, 스펙은 SPEC_IN("번호:하위 이슈 수:닫힌 수 …"), 제목은 T번호
                            st=open; [[ " ${CLOSED_IN:-} " != *" $n "* ]] || st=closed; tot=0; cmp=0
                            for s in ${SPEC_IN:-}; do [[ "${s%%:*}" != "$n" ]] || IFS=: read -r _ tot cmp <<<"$s"; done
                            printf '%s\t%s\t%s\tT%s\n' "$st" "$tot" "$cmp" "$n"
                          elif [[ "$n" == "${PARENT:-x}" ]]; then printf '%s\n' "${SPEC_SUMMARY:-0 0}"; else printf '%s\n' "${SUBS_OUT:-0}"; fi ;;
    esac ;;
esac
GH
chmod +x "$GF/bin/gh"
echo '[{"number":12,"title":"T12","labels":[],"assignees":[]},{"number":11,"title":"T11","labels":[],"assignees":[]}]' > "$GF/issues.json"
echo '[]' > "$GF/prs.json"
# 가짜 sub_issues 응답: kids 11 12 → 열린 ready-for-agent 둘. "번호:상태:라벨,라벨" 로 바꿀 수 있다(kids 11 '12:open:needs-info' '13:closed:ready-for-agent')
kids() { local k n st lb; for k in "$@"; do if [[ "$k" == *:*:* ]]; then IFS=: read -r n st lb <<<"$k"; else n="${k%%:*}"; st=""; lb=ready-for-agent; fi; printf '%s\t%s\t%s\n' "$n" "${st:-open}" "$lb"; done \
  | jq -Rsc 'split("\n") | map(select(. != "") | split("\t") | {number: (.[0] | tonumber), state: .[1], labels: (.[2] | if . == "" then [] else split(",") end)})'; }
qf() {  # $1 함수 호출(bash 문장), 나머지: 환경(VAR=값) → "종료 코드|stdout(줄 사이 ,)|skip 로그(줄 사이 ;)"
  local call="$1"; shift; rm -f "$GF/n" "$GF/k"; : > "$GF/log"
  (cd "$GF" && env PATH="$GF/bin:$PATH" GF="$GF" CALL="$call" "$@" bash -c '
    set -euo pipefail
    OWNER_REPO=o/r; BRANCH_PREFIX=issue-; READY_LABEL=ready-for-agent; SCOPE_LABEL="${SCOPE_LABEL:-}"; PARENT="${PARENT:-}"; IN_REVIEW_LABEL=in-review; ORDER_REGEX="^T(?<n>[0-9]+)"; TICKETS=(); PICK_RECHECK_SEC=0
    log() { case "${1:-}" in title|step|ok|warn|err) [[ $# -lt 2 ]] || shift ;; esac; echo "$*" >> "$GF/log"; }
    source fn.sh
    rc=0; out="$(eval "$CALL" 2>/dev/null)" || rc=$?
    printf "%s|%s|%s\n" "$rc" "$(paste -sd , - <<<"$out")" "$(paste -sd ";" - < "$GF/log")"')
}
# 성공 출력은 전과 같다: blocked_by 는 페이지 합계, sub_issue_count 는 수, open_pr_for 는 PR 번호(없으면 빈 값), candidates 는 번호·담당자 수·제목
[[ "$(qf 'blocked_by 12' BLOCKED_OUT='1\n1')" == "0|2|" && "$(qf 'blocked_by 12')" == "0|0|" ]] || fail "blocked_by 성공 출력: $(qf 'blocked_by 12' BLOCKED_OUT='1\n1') / $(qf 'blocked_by 12')"
[[ "$(qf 'sub_issue_count 12' SUBS_OUT=3)" == "0|3|" ]] || fail "sub_issue_count 성공 출력: $(qf 'sub_issue_count 12' SUBS_OUT=3)"
echo '[{"number":120,"headRefName":"issue-12"}]' > "$GF/prs.json"
[[ "$(qf 'open_pr_for 12')" == "0|120|" && "$(qf 'open_pr_for 11')" == "0||" ]] || fail "open_pr_for 성공 출력: $(qf 'open_pr_for 12') / $(qf 'open_pr_for 11')"
echo '[]' > "$GF/prs.json"
[[ "$(qf candidates)" == $'0|11\t0\tT11,12\t0\tT12|' ]] || fail "candidates 성공 출력: $(qf candidates)"
[[ "$(qf candidates PARENT=40 KIDS_OUT="$(kids 12)")" == $'0|12\t0\tT12|' ]] || fail "candidates(--parent) 성공 출력: $(qf candidates PARENT=40 KIDS_OUT="$(kids 12)")"
# gh 가 실패하면 출력 없이 비0 — blocked_by 가 awk 합계 0 으로, open_pr_for·candidates 가 빈 값으로 읽히던 것
[[ "$(qf 'blocked_by 12' FAIL_BLOCKED=12)" == "1||" ]] || fail "blocked_by: gh 실패가 0 으로 읽힘: $(qf 'blocked_by 12' FAIL_BLOCKED=12)"
# 예외: 일시 장애가 아닌 404 는 의존성 API 가 없는 환경(옛 GHES) — 0 에 종료 코드 0, 경고는 한 셸에서 두 번 불러도 한 번
W404='dependencies API not available (HTTP 404) — treating tickets as not blocked'
[[ "$(qf 'blocked_by 12' FAIL_BLOCKED_404=12)" == "0|0|$W404" ]] || fail "blocked_by: 404 를 조회 실패로 읽음(의존성 API 없는 환경): $(qf 'blocked_by 12' FAIL_BLOCKED_404=12)"
[[ "$(qf 'blocked_by 12; blocked_by 11' FAIL_BLOCKED_404=all)" == "0|0,0|$W404" ]] || fail "blocked_by: 404 경고가 한 번이 아님: $(qf 'blocked_by 12; blocked_by 11' FAIL_BLOCKED_404=all)"
[[ "$(qf 'sub_issue_count 12' FAIL_SUBS=12)" == "1||" ]] || fail "sub_issue_count: gh 실패가 성공으로 읽힘: $(qf 'sub_issue_count 12' FAIL_SUBS=12)"
[[ "$(qf 'open_pr_for 12' FAIL_PR=1)" == "1||" ]] || fail "open_pr_for: gh 실패가 'PR 없음'으로 읽힘: $(qf 'open_pr_for 12' FAIL_PR=1)"
[[ "$(qf candidates LIST_FAIL_FROM=1)" == "1||" ]] || fail "candidates: issue list 실패가 빈 목록으로 읽힘: $(qf candidates LIST_FAIL_FROM=1)"
[[ "$(qf candidates PARENT=40 FAIL_KIDS=1)" == "1||" ]] || fail "candidates(--parent): 하위 이슈 조회 실패가 빈 목록으로 읽힘: $(qf candidates PARENT=40 FAIL_KIDS=1)"
# pick_targets: 성공 출력 그대로, 목록 조회 실패는 비0, 후보 검사 실패는 그 티켓만 could not check(다른 티켓은 고른다), 기존 건너뛰기 문구는 그대로
grep -qF 'list="$(candidates)" || return 1' "$GF/fn.sh" || fail "pick_targets 가 candidates 의 종료 코드를 보지 않는다"
[[ "$(qf pick_targets)" == $'0|11\tT11,12\tT12|' ]] || fail "pick_targets 성공 출력: $(qf pick_targets)"
[[ "$(qf pick_targets LIST_FAIL_FROM=1)" == "1||" ]] || fail "pick_targets: 목록 조회 실패가 빈 목록으로 읽힘: $(qf pick_targets LIST_FAIL_FROM=1)"
[[ "$(qf pick_targets FAIL_BLOCKED=11)" == $'0|12\tT12|skip #11 (T11): could not check (GitHub)' ]] || fail "pick_targets: blocked_by 실패인 티켓을 골랐거나 다른 티켓까지 버림: $(qf pick_targets FAIL_BLOCKED=11)"
[[ "$(qf pick_targets FAIL_BLOCKED_404=all)" == $'0|11\tT11,12\tT12|'"$W404" ]] || fail "pick_targets: 404(의존성 API 없음)인데 티켓을 건너뛰거나 경고가 거듭됨: $(qf pick_targets FAIL_BLOCKED_404=all)"
[[ "$(qf pick_targets FAIL_SUBS=12)" == $'0|11\tT11|skip #12 (T12): could not check (GitHub)' ]] || fail "pick_targets: sub_issue_count 실패인 티켓을 골랐거나 다른 티켓까지 버림: $(qf pick_targets FAIL_SUBS=12)"
[[ "$(qf pick_targets FAIL_PR=1)" == "0||skip #11 (T11): could not check (GitHub);skip #12 (T12): could not check (GitHub)" ]] || fail "pick_targets: pr list 실패인데 티켓을 고름: $(qf pick_targets FAIL_PR=1)"
[[ "$(qf pick_targets BLOCKED_OUT=1)" == "0||skip #11 (T11): blocked by an open issue;skip #12 (T12): blocked by an open issue" ]] || fail "pick_targets: 막힌 티켓 건너뛰기 문구가 바뀜: $(qf pick_targets BLOCKED_OUT=1)"
[[ "$(qf pick_targets SUBS_OUT=2)" == "0||skip #11 (T11): spec issue with sub-issues;skip #12 (T12): spec issue with sub-issues" ]] || fail "pick_targets: 스펙 이슈 건너뛰기 문구가 바뀜: $(qf pick_targets SUBS_OUT=2)"
echo '[{"number":120,"headRefName":"issue-12"}]' > "$GF/prs.json"
[[ "$(qf pick_targets)" == $'0|11\tT11|skip #12 (T12): PR already open' ]] || fail "pick_targets: PR 열린 티켓 건너뛰기 문구가 바뀜: $(qf pick_targets)"
echo '[]' > "$GF/prs.json"
# 번호 지정 티켓 하나의 조회(given_ticket, #46·#53): issue_facts 한 번으로 열림·닫힘·스펙(하위 이슈 있음)을 가른다. 스펙이면 다시 돌릴 명령(--parent)을,
# 하위 이슈가 모두 닫힌 스펙이면 스펙을 닫으라는 문구를 GIVEN_WHY 에 둔다. 닫힌 스펙은 닫힘(건너뜀). 조회 실패는 빈 상태
gt() { qf 'given_ticket '"$1"'; echo "$GIVEN_STATE/$GIVEN_TITLE/$GIVEN_WHY"' "${@:2}"; }
[[ "$(gt 12)" == "0|open/T12/|" && "$(gt 12 CLOSED_IN=12)" == "0|closed/T12/|" && "$(gt 40 SPEC_IN=40:2:2 CLOSED_IN=40)" == "0|closed/T40/|" ]] \
  || fail "given_ticket(열림·닫힘·닫힌 스펙): $(gt 12) / $(gt 12 CLOSED_IN=12) / $(gt 40 SPEC_IN=40:2:2 CLOSED_IN=40)"
[[ "$(gt 40 SPEC_IN='11:0:0 40:5:1')" == "0|spec/T40/#40 (T40) is a spec issue with 4 open sub-issues — run them with: bash scripts/ticket-loop.sh --parent 40|" \
   && "$(gt 40 SPEC_IN=40:1:0)" == "0|spec/T40/#40 (T40) is a spec issue with 1 open sub-issue — run them with: bash scripts/ticket-loop.sh --parent 40|" ]] \
  || fail "given_ticket(스펙 — 열린 하위 이슈): $(gt 40 SPEC_IN='11:0:0 40:5:1') / $(gt 40 SPEC_IN=40:1:0)"
[[ "$(gt 40 SPEC_IN=40:2:2)" == "0|spec/T40/#40 (T40) is a spec issue whose sub-issues are all closed — nothing to implement; close the spec instead|" ]] \
  || fail "given_ticket(하위 이슈가 모두 닫힌 스펙): $(gt 40 SPEC_IN=40:2:2)"
[[ "$(gt 12 FAIL_SUBS=12)" == "0|//|" ]] || fail "given_ticket: 조회 실패가 상태로 읽힘: $(gt 12 FAIL_SUBS=12)"
# 후보 0행(#22): 조회가 성공했는데 목록이 비면(issue list 가 [], 또는 --parent 의 sub_issues 가 []) 비0(2)에 로그 한 줄 — "후보는 있었지만 모두
# 걸러짐"(0, skip 줄)과 구분된다. 모두 걸러진 경우는 위의 BLOCKED_OUT·SUBS_OUT 검사대로 0
E0='ticket lookup returned 0 candidates'
[[ "$(qf pick_targets LIST_EMPTY_FROM=1)" == "2||$E0" ]] || fail "pick_targets: issue list 의 빈 응답이 0행으로 표시되지 않음: $(qf pick_targets LIST_EMPTY_FROM=1)"
[[ "$(qf pick_targets PARENT=40 KIDS_EMPTY_FROM=1)" == "2||$E0" ]] || fail "pick_targets(--parent): sub_issues 의 빈 응답이 0행으로 표시되지 않음: $(qf pick_targets PARENT=40 KIDS_EMPTY_FROM=1)"
[[ "$(qf pick_targets PARENT=40 KIDS_OUT="$(kids 11 12)")" == $'0|11\tT11,12\tT12|' ]] || fail "pick_targets(--parent) 성공 출력: $(qf pick_targets PARENT=40 KIDS_OUT="$(kids 11 12)")"
# 스펙의 하위 이슈(spec_sub_issues): 번호·상태·라벨, 조회 실패는 비0
[[ "$(qf 'spec_sub_issues 40' PARENT=40 KIDS_OUT="$(kids 11 '12:closed:')")" == '0|[{"number":11,"state":"open","labels":["ready-for-agent"]},{"number":12,"state":"closed","labels":[]}]|' && "$(qf 'spec_sub_issues 40' PARENT=40 FAIL_KIDS=1)" == "1||" ]] \
  || fail "spec_sub_issues: $(qf 'spec_sub_issues 40' PARENT=40 KIDS_OUT="$(kids 11 '12:closed:')") / $(qf 'spec_sub_issues 40' PARENT=40 FAIL_KIDS=1)"
# 빈 목록과 스펙 맞춰 보기(spec_empty_list_check): 요약(SPEC_SUMMARY "total completed")에 열린 하위 이슈가 없으면 빈 목록이 맞다(출력 없음, 하위 이슈 조회도
# 안 한다). 있으면 sub_issues 가 total 보다 적게 왔거나(빈·부분 응답), 열린·ready(+scope)·in-review 아님인 하위 이슈가 있으면 이유를 낸다. 열린 것이
# 전부 ready 라벨이 없거나 in-review 면 빈 목록이 맞다. 요약·하위 이슈 조회 실패는 비0
sec() { qf 'spec_empty_list_check 40' PARENT=40 "$@"; }
[[ "$(sec SPEC_SUMMARY='14 14' FAIL_KIDS=1)" == "0||" ]] || fail "spec_empty_list_check(열린 하위 이슈 0 → 빈 목록 맞음, 하위 이슈 조회 없이): $(sec SPEC_SUMMARY='14 14' FAIL_KIDS=1)"
[[ "$(sec SPEC_SUMMARY='14 11')" == "0|the sub_issues lookup returned 0 of 14 sub-issues of spec #40 (3 open)|" ]] || fail "spec_empty_list_check(sub_issues 가 빈 응답): $(sec SPEC_SUMMARY='14 11')"
[[ "$(sec SPEC_SUMMARY='3 1' KIDS_OUT="$(kids 11 12)")" == "0|the sub_issues lookup returned 2 of 3 sub-issues of spec #40 (2 open)|" ]] || fail "spec_empty_list_check(sub_issues 가 부분 응답): $(sec SPEC_SUMMARY='3 1' KIDS_OUT="$(kids 11 12)")"
[[ "$(sec SPEC_SUMMARY='3 1' KIDS_OUT="$(kids 11 12 '13:closed:')")" == "0|spec #40 has 2 open ready-for-agent sub-issues the lookup did not return|" ]] \
  || fail "spec_empty_list_check(issue list 가 빈 응답 — 열린 ready 하위 이슈가 있다): $(sec SPEC_SUMMARY='3 1' KIDS_OUT="$(kids 11 12 '13:closed:')")"
[[ "$(sec SPEC_SUMMARY='2 1' KIDS_OUT="$(kids 11 '13:closed:')")" == "0|spec #40 has 1 open ready-for-agent sub-issue the lookup did not return|" ]] || fail "spec_empty_list_check(단수): $(sec SPEC_SUMMARY='2 1' KIDS_OUT="$(kids 11 '13:closed:')")"
[[ "$(sec SPEC_SUMMARY='3 0' KIDS_OUT="$(kids '11:open:needs-info' '12:open:ready-for-agent,in-review' '13:open:ready-for-human')")" == "0||" ]] \
  || fail "spec_empty_list_check(열린 것이 전부 ready 아님·in-review → 빈 목록 맞음): $(sec SPEC_SUMMARY='3 0' KIDS_OUT="$(kids '11:open:needs-info' '12:open:ready-for-agent,in-review' '13:open:ready-for-human')")"
[[ "$(sec SPEC_SUMMARY='1 0' KIDS_OUT="$(kids 11)" SCOPE_LABEL=area-x)" == "0||" ]] || fail "spec_empty_list_check(--label 범위 밖의 열린 ready → 빈 목록 맞음): $(sec SPEC_SUMMARY='1 0' KIDS_OUT="$(kids 11)" SCOPE_LABEL=area-x)"
[[ "$(sec SPEC_SUMMARY='14 11' FAIL_SUBS=40)" == "1||" && "$(sec SPEC_SUMMARY='14 11' FAIL_KIDS=1)" == "1||" ]] || fail "spec_empty_list_check(조회 실패): $(sec SPEC_SUMMARY='14 11' FAIL_SUBS=40) / $(sec SPEC_SUMMARY='14 11' FAIL_KIDS=1)"
# 티켓 사이의 조회(pick_next_targets, #22): 후보 0행이면 PICK_RECHECK_SEC 쉬고 한 번 더 — 두 번째가 목록을 주면 그 목록(0). 두 번째도 0행이면
# 빈 목록으로 확정(0)하되, --parent 면 스펙과 맞춰 봐서(spec_empty_list_check) 말이 안 되면 믿지 않는다(2). 어느 조회든 실패하면 1. 후보가 있었지만
# 모두 걸러진 빈 목록은 재확인 없이 0(skip 줄)
RC='empty ticket list — re-checking in 0s'
NT='ticket list empty but spec #40 has 2 open ready-for-agent sub-issues the lookup did not return — not trusting it'
[[ "$(qf pick_next_targets LIST_EMPTY_FROM=1 LIST_EMPTY_TO=1)" == $'0|11\tT11,12\tT12|'"$E0;$RC" ]] || fail "pick_next_targets: issue list 가 한 번 비었다 회복 → 두 번째 목록이어야: $(qf pick_next_targets LIST_EMPTY_FROM=1 LIST_EMPTY_TO=1)"
[[ "$(qf pick_next_targets PARENT=40 KIDS_OUT="$(kids 11 12)" KIDS_EMPTY_FROM=1 KIDS_EMPTY_TO=1)" == $'0|11\tT11,12\tT12|'"$E0;$RC" ]] || fail "pick_next_targets(--parent): sub_issues 가 한 번 비었다 회복: $(qf pick_next_targets PARENT=40 KIDS_OUT="$(kids 11 12)" KIDS_EMPTY_FROM=1 KIDS_EMPTY_TO=1)"
[[ "$(qf pick_next_targets LIST_EMPTY_FROM=1)" == "0||$E0;$RC;$E0" ]] || fail "pick_next_targets: 두 번 다 0행(--parent 없음) → 빈 목록 확정이어야: $(qf pick_next_targets LIST_EMPTY_FROM=1)"
[[ "$(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 2' LIST_EMPTY_FROM=1)" == "0||$E0;$RC;$E0" ]] || fail "pick_next_targets(--parent, 열린 하위 이슈 0): 빈 목록 확정이어야: $(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 2' LIST_EMPTY_FROM=1)"
[[ "$(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 0' KIDS_OUT="$(kids 11 12)" LIST_EMPTY_FROM=1)" == "2||$E0;$RC;$E0;$NT" ]] \
  || fail "pick_next_targets(--parent, 열린 ready 하위 이슈 둘): 빈 목록을 믿음: $(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 0' KIDS_OUT="$(kids 11 12)" LIST_EMPTY_FROM=1)"
[[ "$(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 0' KIDS_OUT="$(kids '11:open:needs-info' '12:open:ready-for-agent,in-review')" LIST_EMPTY_FROM=1)" == "0||$E0;$RC;$E0" ]] \
  || fail "pick_next_targets(--parent, 열린 것이 전부 ready 아님·in-review → 빈 목록 확정): $(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 0' KIDS_OUT="$(kids '11:open:needs-info' '12:open:ready-for-agent,in-review')" LIST_EMPTY_FROM=1)"
[[ "$(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 0' FAIL_SUBS=40 LIST_EMPTY_FROM=1)" == "1||$E0;$RC;$E0" ]] || fail "pick_next_targets(--parent, 스펙 조회 실패): 조회 실패(1)여야: $(qf pick_next_targets PARENT=40 SPEC_SUMMARY='2 0' FAIL_SUBS=40 LIST_EMPTY_FROM=1)"
[[ "$(qf pick_next_targets LIST_FAIL_FROM=1)" == "1||" && "$(qf pick_next_targets LIST_EMPTY_FROM=1 LIST_EMPTY_TO=1 LIST_FAIL_FROM=2)" == "1||$E0;$RC" ]] \
  || fail "pick_next_targets: 조회 실패가 1 이 아님: $(qf pick_next_targets LIST_FAIL_FROM=1) / $(qf pick_next_targets LIST_EMPTY_FROM=1 LIST_EMPTY_TO=1 LIST_FAIL_FROM=2)"
[[ "$(qf pick_next_targets BLOCKED_OUT=1)" == "0||skip #11 (T11): blocked by an open issue;skip #12 (T12): blocked by an open issue" ]] || fail "pick_next_targets: 모두 걸러진 빈 목록인데 재확인함: $(qf pick_next_targets BLOCKED_OUT=1)"
[[ "$(qf pick_next_targets)" == $'0|11\tT11,12\tT12|' ]] || fail "pick_next_targets 성공 출력: $(qf pick_next_targets)"
echo "ok  GitHub 조회 실패 — 조회 넷은 비0, pick_targets 는 목록 실패 비0·후보 검사 실패 could not check(성공 출력 그대로)"

# 묶어 돌리는 병합 뒤 검증(POST_MERGE_EVERY): 창(아직 검증하지 않은 병합)의 저장·읽기, 언제 돌릴지(pm_due), 묶음 검증의 결과 문자열과
# 창 닫기, 묶음이 재실행까지 실패하면 실패한 테스트만 다시 돌리는 명령으로 처음 실패하는 병합을 이분 탐색, 멈춤 사유, 루프 끝의 검증.
# 실제 git 저장소(origin 역할 bare + 메인 체크아웃)에 병합 커밋 넷(#11~#14)을 쌓고 셋째(#13)가 테스트를 깨뜨린다(broken 파일)
W="$(cd "$T" && pwd -P)/pmwin"; mkdir -p "$W"
git -C "$W" init -q --bare origin.git
git clone -q "$W/origin.git" "$W/repo" 2>/dev/null
pmw_commit() { [[ -z "${2:-}" ]] || touch "$W/repo/$2"; git -C "$W/repo" add -A; git -C "$W/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$1"; git -C "$W/repo" rev-parse HEAD; }
C0="$(pmw_commit init)"; C1="$(pmw_commit 'merge #11' a)"; C2="$(pmw_commit 'merge #12' b)"; C3="$(pmw_commit 'merge #13' broken)"; C4="$(pmw_commit 'merge #14' c)"
git -C "$W/repo" push -q origin HEAD:main 2>/dev/null; git -C "$W/repo" fetch -q origin
sed -n '/^# ---------- 병합 뒤 검증 ----------/,/^# ---------- 티켓 기록 · 스펙 리포트 ----------/p' "$KIT/files/scripts/ticket-loop.sh" > "$W/fn.sh"
sed -n '/^abs_path() /p; /^bg_wait() {/,/^}/p; /^PH_NAME=/p; /^phase() {/,/^}/p; /^limit_wait_sec() /p; /^pick_next_targets() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" >> "$W/fn.sh"
for f in pm_count pm_list pm_cover pm_of pm_save pm_load pm_add pm_spec_closed pm_passed pm_due pm_exec pm_probe pm_describe pm_bisect pm_window_json post_merge_recover pm_flush_end; do
  grep -q "^${f}() {" "$W/fn.sh" || fail "병합 뒤 검증 절에 ${f} 가 없음"
done
WIN4="$(printf '11\t21\t%s\n12\t22\t%s\n13\t23\t%s\n14\t24\t%s' "$C1" "$C2" "$C3" "$C4")"
# $1 실행할 bash 문장들(창·설정·호출) → 출력(stderr 포함). 함수 로그는 단계 이름 없이도 찍힌다.
# PMW_DIR 을 주면 그 디렉터리의 픽스처(repo·wt·state.json)에서 돈다 — 안에서는 그 디렉터리가 $W 다
pmw() {
  local d="${PMW_DIR:-$W}"
  rm -rf "$d/repo/.ticket-loop" "$d/state.json"
  (cd "$d/repo" && FN="$W/fn.sh" W="$d" BODY="$1" bash -c '
    set -euo pipefail
    ROOT="$(git rev-parse --show-toplevel)"; MAIN_WT="$ROOT"; OWNER_REPO=o/r; BASE_BRANCH=main; POST_MERGE_COPY=""; POST_MERGE_KEEP=""; POST_MERGE_PORT=""; PORT_WAIT_SEC=0
    POST_MERGE_CMD="exit 0"; POST_MERGE_RETRY_CMD=""; POST_MERGE_WORKTREE="$W/wt"; POST_MERGE=1; POST_MERGE_EVERY=4
    TICKETS=(); MAX=0; done_count=0; PROCESSED=""; CLOSED_SPECS=""; PARENT=""; PICK_RECHECK_SEC=0
    log() { case "${1:-}" in title|step|ok|warn|err) [[ $# -lt 2 ]] || shift ;; esac; echo "$*" >&2; }   # 실제 log 처럼 stderr — 명령 치환(pm_due 의 대상 조회)에 섞이지 않게
    dim_lines() { local l; while IFS= read -r l; do echo "  $l"; done; }; fmt_epoch() { echo "$1"; }
    post_merge_flaky_record() { echo "FLAKY_RECORD $1"; }; die() { echo "DIE $*"; exit 7; }
    pick_targets() { echo "PICK" >&2; printf "%b" "${PICK:-}"; }   # pick_next_targets 는 실제 함수(fn.sh) — 가짜 pick_targets 를 부른다
    source "$FN"
    PM_STATE_FILE="$W/state.json"; LOG_FILE="$(abs_path .ticket-loop/loop-0101.log)"
    eval "$BODY"' 2>&1)
}
s7() { printf '%s' "${1:0:7}"; }

# 창 저장·읽기: 처음 연 창의 시작은 첫 병합의 부모, 결과 꼬리는 다른 병합이 섞일 때만, 통과하면 창을 닫고 그 커밋이 시작
out="$(pmw "pm_add 11 21 $C1; pm_add 12 22 $C2; pm_add 13 '' ''
  echo \"BASE=\$PM_BASE COUNT=\$(pm_count) LIST=\$(pm_list) COVER11=[\$(pm_cover 11)] COVER13=[\$(pm_cover 13)]\"; jq -c . \"\$PM_STATE_FILE\"
  PM_BASE=x; PM_PENDING=; pm_load; echo \"LOADED=\$PM_BASE|\$(pm_count)|\$(pm_list)\"
  pm_passed $C4; echo \"PASSED=\$PM_BASE|\$(pm_count)\"; jq -c . \"\$PM_STATE_FILE\"
  PM_BASE=; pm_save; [[ ! -e \"\$PM_STATE_FILE\" ]] && echo REMOVED")" || fail "창 저장·읽기 실패: $out"
grep -qxF "BASE=$C0 COUNT=3 LIST=#11 #12 #13 COVER11=[, covering #11 #12 #13] COVER13=[, covering #11 #12 #13]" <<<"$out" \
  && grep -qxF "{\"base\":\"$C0\",\"pending\":[{\"issue\":11,\"pr\":21,\"commit\":\"$C1\"},{\"issue\":12,\"pr\":22,\"commit\":\"$C2\"},{\"issue\":13,\"pr\":null,\"commit\":null}],\"spec_complete\":[]}" <<<"$out" \
  && grep -qxF "LOADED=$C0|3|#11 #12 #13" <<<"$out" && grep -qxF "PASSED=$C4|0" <<<"$out" && grep -qxF "{\"base\":\"$C4\",\"pending\":[],\"spec_complete\":[]}" <<<"$out" && grep -qx REMOVED <<<"$out" \
  || fail "창 저장·읽기: $out"
out="$(pmw "pm_add 14 24 $C4; echo \"COVER=[\$(pm_cover 14)]\"")"; grep -qxF 'COVER=[]' <<<"$out" || fail "창에 그 티켓 하나뿐인데 결과 꼬리가 붙음: $out"
# 시작 커밋이 기본 브랜치에 없으면(강제 push) 시작만 버리고 병합은 남긴다. 못 읽는 파일은 무시
out="$(pmw "printf '%s' '{\"base\":\"0123456789012345678901234567890123456789\",\"pending\":[{\"issue\":11,\"pr\":21,\"commit\":\"$C1\"}]}' > \"\$PM_STATE_FILE\"; pm_load; echo \"LOADED=[\$PM_BASE]|\$(pm_list)\"
  echo '{oops' > \"\$PM_STATE_FILE\"; PM_PENDING=; pm_load; echo \"BROKEN=[\$(pm_list)]\"")"
grep -qxF 'LOADED=[]|#11' <<<"$out" && grep -q 'not on origin/main any more' <<<"$out" && grep -qxF 'BROKEN=[]' <<<"$out" && grep -q 'unreadable state' <<<"$out" \
  || fail "창 읽기(기본 브랜치에 없는 시작, 깨진 파일): $out"
echo "ok  묶어 돌리는 검증 — 창 저장·읽기·닫기"

# 언제 돌리나: 창이 POST_MERGE_EVERY개 찼을 때, 스펙이 끝났을 때, 이번 실행의 마지막 티켓(--max, 번호 지정, 자동 선택이면 다음 대상이
# 없을 때). 미룰 때는 미리 계산한 대상을 메인 고리에 넘긴다. 찼으면 다음 대상을 계산하지 않는다
due() { pmw "PM_PENDING=\"\$(printf '%s\n' \"$WIN4\" | awk 'NR <= $1')\"; $2; rc=0; pm_due ${3:-12} ${4:-0} || rc=\$?; echo \"DUE=\$rc WHY=\$PM_WHY SET=\$NEXT_TARGETS_SET\""; }
[[ "$(due 2 'PICK="15\tT05\n"')" == $'PICK\nDUE=1 WHY= SET=1' ]] || fail "pm_due(다음 대상 있음 → 미룸): $(due 2 'PICK="15\tT05\n"')"
[[ "$(due 2 'PICK="12\tT02\n11\tT01\n"; PROCESSED=" 11"')" == $'PICK\nDUE=0 WHY=no more tickets SET=0' ]] || fail "pm_due(남은 대상이 이 티켓·처리한 티켓뿐 → 돌림): $(due 2 'PICK="12\tT02\n11\tT01\n"; PROCESSED=" 11"')"
[[ "$(due 4 'PICK="15\tT05\n"' 14)" == 'DUE=0 WHY=every 4 merged tickets SET=0' ]] || fail "pm_due(창이 참 — 다음 대상 계산 없이): $(due 4 'PICK="15\tT05\n"' 14)"
[[ "$(due 1 'POST_MERGE_EVERY=1')" == 'DUE=0 WHY=every 1 merged ticket SET=0' ]] || fail "pm_due(병합마다): $(due 1 'POST_MERGE_EVERY=1')"
# 0 이면 개수로는 돌리지 않는다 — 스펙 끝·실행의 마지막에만
[[ "$(due 4 'POST_MERGE_EVERY=0; PICK="15\tT05\n"')" == $'PICK\nDUE=1 WHY= SET=1' ]] || fail "pm_due(0 — 창이 차도 미룸): $(due 4 'POST_MERGE_EVERY=0; PICK="15\tT05\n"')"
[[ "$(due 4 'POST_MERGE_EVERY=0; CLOSED_SPECS=" 40"' 12 40)" == 'DUE=0 WHY=spec #40 complete SET=0' && "$(due 4 'POST_MERGE_EVERY=0')" == $'PICK\nDUE=0 WHY=no more tickets SET=0' ]] \
  || fail "pm_due(0 — 스펙 끝·실행의 마지막에는 돌림): $(due 4 'POST_MERGE_EVERY=0; CLOSED_SPECS=" 40"' 12 40) / $(due 4 'POST_MERGE_EVERY=0')"
[[ "$(pmw "PM_PENDING=\"\$(head -n 2 <<<\"$WIN4\")\"; pm_of; echo; POST_MERGE_EVERY=0; pm_of")" == $'2/4\n2' ]] || fail "미룬 병합 수 표시(2/4, 0 이면 2)"
[[ "$(due 2 'CLOSED_SPECS=" 39 40"' 12 40)" == 'DUE=0 WHY=spec #40 complete SET=0' ]] || fail "pm_due(스펙 끝): $(due 2 'CLOSED_SPECS=" 39 40"' 12 40)"
[[ "$(due 2 'MAX=3; done_count=2')" == 'DUE=0 WHY=last ticket of this run SET=0' && "$(due 2 'TICKETS=(11 12 13); TICKET_IDX=2; done_count=2')" == 'DUE=0 WHY=last ticket of this run SET=0' ]] \
  || fail "pm_due(--max·번호 지정의 마지막): $(due 2 'MAX=3; done_count=2') / $(due 2 'TICKETS=(11 12 13); TICKET_IDX=2; done_count=2')"
[[ "$(due 2 'TICKETS=(11 12 13); TICKET_IDX=1; done_count=1')" == 'DUE=1 WHY= SET=0' ]] || fail "pm_due(번호 지정 중간 — 대상을 계산하지 않고 미룸): $(due 2 'TICKETS=(11 12 13); TICKET_IDX=1; done_count=1')"
# 번호 지정의 마지막은 목록의 자리로 본다 — 도중에 닫혀 건너뛴 번호는 처리 건수에 없다(#46): 셋째 자리면 처리한 것이 하나여도 마지막이다
[[ "$(due 2 'TICKETS=(11 12 13); TICKET_IDX=2; done_count=1')" == 'DUE=0 WHY=last ticket of this run SET=0' ]] || fail "pm_due(번호 지정 — 건너뛴 번호 뒤의 마지막): $(due 2 'TICKETS=(11 12 13); TICKET_IDX=2; done_count=1')"
[[ "$(due 0 'CLOSED_SPECS=" 40"' 12 40)" == 'DUE=1 WHY= SET=0' ]] || fail "pm_due(창이 비면 돌리지 않음): $(due 0 'CLOSED_SPECS=" 40"' 12 40)"
# 다음 대상 조회가 실제로 실패할 때(가짜 gh 의 issue list 가 502 — $GF) 미룬다. pick_targets 를 통째로 가짜로 바꾸지 않고 candidates 까지 실제 함수로
# (0.9.9 의 이 분기는 pick_targets 가 실패를 돌려주지 못해 닿지 않았다 — #8). 같은 길로 성공하면 다음 대상(#11)을 메인 고리에 넘긴다
PMQ="PATH=$GF/bin:\$PATH; export GF=$GF; rm -f $GF/n $GF/k; BRANCH_PREFIX=issue-; READY_LABEL=ready-for-agent; SCOPE_LABEL=; PARENT=; IN_REVIEW_LABEL=in-review; ORDER_REGEX='^T(?<n>[0-9]+)'; PICK_RECHECK_SEC=0; source $GF/fn.sh"
[[ "$(due 2 "$PMQ; export LIST_FAIL_FROM=1")" == $'gh: HTTP 502: Bad Gateway (https://api.github.com/x)\nDUE=1 WHY= SET=0' ]] || fail "pm_due(다음 대상 조회 실패 → 죽지 않고 미룸): $(due 2 "$PMQ; export LIST_FAIL_FROM=1")"
[[ "$(due 2 "$PMQ")" == 'DUE=1 WHY= SET=1' ]] || fail "pm_due(실제 조회로 다음 대상 있음 → 미루고 목록을 넘김): $(due 2 "$PMQ")"
# 성공한 빈 응답(#22): issue list(또는 --parent 의 sub_issues)가 한 번 [] 을 주고 다음에 목록을 주면 재확인 뒤 미루고 그 목록을 넘긴다 —
# 전에는 "no more tickets" 로 검증을 앞당겼다(실측). 두 번 다 비고 스펙에 열린 하위 이슈가 남으면 미룬다(메인 고리가 다시 계산한다);
# 두 번 다 비고 --parent 가 없거나 열린 하위 이슈가 0 이면 그때 "no more tickets". 모두 걸러진 빈 목록은 재확인 없이 "no more tickets"
[[ "$(due 2 "$PMQ; export LIST_EMPTY_FROM=1 LIST_EMPTY_TO=1")" == "$E0"$'\n'"$RC"$'\nDUE=1 WHY= SET=1' ]] || fail "pm_due(issue list 가 한 번 빔 → 재확인 뒤 미룸): $(due 2 "$PMQ; export LIST_EMPTY_FROM=1 LIST_EMPTY_TO=1")"
K2="$(kids 11 12)"
[[ "$(due 2 "$PMQ; export PARENT=40 KIDS_OUT='$K2' KIDS_EMPTY_FROM=1 KIDS_EMPTY_TO=1")" == "$E0"$'\n'"$RC"$'\nDUE=1 WHY= SET=1' ]] \
  || fail "pm_due(--parent 의 sub_issues 가 한 번 빔 → 재확인 뒤 미룸): $(due 2 "$PMQ; export PARENT=40 KIDS_OUT='$K2' KIDS_EMPTY_FROM=1 KIDS_EMPTY_TO=1")"
[[ "$(due 2 "$PMQ; export PARENT=40 SPEC_SUMMARY='14 11' LIST_EMPTY_FROM=1")" == "$E0"$'\n'"$RC"$'\n'"$E0"$'\nticket list empty but the sub_issues lookup returned 0 of 14 sub-issues of spec #40 (3 open) — not trusting it\nDUE=1 WHY= SET=0' ]] \
  || fail "pm_due(두 번 다 빔, 스펙에 열린 하위 이슈 → 미룸): $(due 2 "$PMQ; export PARENT=40 SPEC_SUMMARY='14 11' LIST_EMPTY_FROM=1")"
[[ "$(due 2 "$PMQ; export LIST_EMPTY_FROM=1")" == "$E0"$'\n'"$RC"$'\n'"$E0"$'\nDUE=0 WHY=no more tickets SET=0' ]] || fail "pm_due(두 번 다 빔, --parent 없음 → 돌림): $(due 2 "$PMQ; export LIST_EMPTY_FROM=1")"
[[ "$(due 2 "$PMQ; export PARENT=40 SPEC_SUMMARY='14 14' LIST_EMPTY_FROM=1")" == "$E0"$'\n'"$RC"$'\n'"$E0"$'\nDUE=0 WHY=no more tickets SET=0' ]] || fail "pm_due(두 번 다 빔, 열린 하위 이슈 0 → 돌림): $(due 2 "$PMQ; export PARENT=40 SPEC_SUMMARY='14 14' LIST_EMPTY_FROM=1")"
K3="$(kids '11:open:needs-info' '12:open:ready-for-agent,in-review')"
[[ "$(due 2 "$PMQ; export PARENT=40 SPEC_SUMMARY='2 0' KIDS_OUT='$K3' LIST_EMPTY_FROM=1")" == "$E0"$'\n'"$RC"$'\n'"$E0"$'\nDUE=0 WHY=no more tickets SET=0' ]] \
  || fail "pm_due(두 번 다 빔, 열린 것이 전부 ready 아님·in-review → 돌림): $(due 2 "$PMQ; export PARENT=40 SPEC_SUMMARY='2 0' KIDS_OUT='$K3' LIST_EMPTY_FROM=1")"
[[ "$(due 2 "$PMQ; export BLOCKED_OUT=1")" == $'skip #11 (T11): blocked by an open issue\nskip #12 (T12): blocked by an open issue\nDUE=0 WHY=no more tickets SET=0' ]] \
  || fail "pm_due(모두 걸러진 빈 목록 → 재확인 없이 돌림): $(due 2 "$PMQ; export BLOCKED_OUT=1")"
echo "ok  묶어 돌리는 검증 — 언제 돌리나(창이 참·스펙 끝·실행의 마지막)"

# 묶음 검증: 통과·재실행 통과면 결과에 덮은 병합을 적고 창을 닫는다(시작 = 검증한 커밋)
pmv() { pmw "PM_BASE=$C0; PM_PENDING=\"$WIN4\"; $1; rc=0; run_post_merge 14 || rc=\$?
  echo \"RC=\$rc\"; echo \"RESULT=\$POST_MERGE_RESULT\"; echo \"WIN=\$PM_BASE|\$(pm_count)\"; echo \"HEAD=\$(git -C \"\$W/wt\" rev-parse HEAD)\"; echo \"PH=\$PH_POST\"
  ls .ticket-loop | sed 's/^/FILE /'"; }
out="$(pmv 'POST_MERGE_CMD="exit 0"')"
grep -qE '^RESULT=passed in [0-9]+s, covering #11 #12 #13 #14$' <<<"$out" && grep -qxF "WIN=$C4|0" <<<"$out" && grep -qxF '#14: this check covers the merged tickets #11 #12 #13 #14' <<<"$out" \
  || fail "묶음 검증 통과: $out"
out="$(pmv 'POST_MERGE_CMD="exit 1"; POST_MERGE_RETRY_CMD="exit 0"')"
grep -qE '^RESULT=passed on retry in [0-9]+s \(first run failed in [0-9]+s\), covering #11 #12 #13 #14$' <<<"$out" && grep -qxF "WIN=$C4|0" <<<"$out" && grep -qx 'FLAKY_RECORD 14' <<<"$out" \
  || fail "묶음 검증 재실행 통과: $out"
# 재실행까지 실패하면 이분 탐색: 창의 시작(통과해야 성립)과 #12(통과)·#13(실패)을 다시 돌려 #13 을 찾고, 검증 워크트리는 끝으로 되돌린다.
# 창은 닫지 않는다. 다시 돌린 시간도 병합 뒤 검증 시간에 든다
FULL='echo full; test ! -e broken'; PROBE='test -s "$POST_MERGE_FAILED_LOG" && echo probe && sleep 1 && test ! -e broken'
out="$(pmv "POST_MERGE_CMD='$FULL'; POST_MERGE_RETRY_CMD='$PROBE'")"
grep -qE "^RESULT=failed on retry in [0-9]+s \(first run failed in [0-9]+s\), covering #11 #12 #13 #14; first failing merge: #13 \(PR #23, commit $(s7 "$C3")\)$" <<<"$out" \
  || fail "이분 탐색 결과 문자열: $out"
[[ "$(grep '^FILE post-merge-14-bisect-' <<<"$out" | sort | tr '\n' ' ')" == "$(printf 'FILE post-merge-14-bisect-%s.log\n' "$(s7 "$C0")" "$(s7 "$C2")" "$(s7 "$C3")" | sort | tr '\n' ' ')" ]] \
  || fail "이분 탐색이 시작·#12·#13 만 다시 돌려야 함: $(grep '^FILE' <<<"$out")"
grep -qxF "HEAD=$C4" <<<"$out" && grep -qxF "WIN=$C0|4" <<<"$out" && [[ "$(sed -n 's/^PH=//p' <<<"$out")" -ge 3 ]] \
  && grep -qF "#14: failed tests at $(s7 "$C3") merge #13 — fail" <<<"$out" && grep -qF "#14: failed tests at $(s7 "$C2") merge #12 — pass" <<<"$out" \
  || fail "이분 탐색 뒤 워크트리·창·시간·줄: $out"
# 창의 시작에서도 실패하면 탐색이 성립하지 않는다(플레이크·환경·테스트를 못 고름) — 한 번만 돌리고 그렇게 적는다
out="$(pmv "POST_MERGE_CMD='$FULL'; POST_MERGE_RETRY_CMD='exit 1'")"
grep -qF "; first failing merge not found: the failed tests fail at $(s7 "$C0") (last passed) too" <<<"$out" && [[ "$(grep -c '^FILE post-merge-14-bisect-' <<<"$out")" == 1 ]] \
  || fail "창의 시작에서도 실패하는 이분 탐색: $out"
# 처음 실패하는 커밋이 창의 병합이 아니면(사람이 병합) 커밋과 제목을 적는다
out="$(pmw "PM_BASE=$C0; PM_PENDING=\"\$(grep -v '^13' <<<\"$WIN4\")\"; POST_MERGE_CMD='$FULL'; POST_MERGE_RETRY_CMD='$PROBE'; run_post_merge 14 || true; echo \"RESULT=\$POST_MERGE_RESULT\"")"
grep -qF "; first failing merge: commit $(s7 "$C3") merge #13" <<<"$out" || fail "창 밖 커밋을 찾았을 때: $out"
out="$(pmw "PM_PENDING=\"\$(printf '12\t\t%s' $C2)\"; pm_describe $C2 \"\$W/repo\"")"
[[ "$out" == "#12 (commit $(s7 "$C2"))" ]] || fail "PR 을 모르는 창의 병합(빈 칸): $out"
# 탐색 중 포트가 끝내 안 비면 거기서 그친다
out="$(pmv "POST_MERGE_CMD='$FULL'; POST_MERGE_RETRY_CMD='touch \"\$W/busy\"; exit 1'; POST_MERGE_PORT=3999; rm -f \"\$W/busy\"; port_in_use() { [[ -e \"\$W/busy\" ]]; }; port_holder() { echo x; }")"
grep -qF '; first failing merge not found: port 3999 did not free up' <<<"$out" && ! grep -q '^FILE post-merge-14-bisect-' <<<"$out" || fail "이분 탐색 중 포트: $out"
rm -f "$W/busy"
# 재실행 명령이 없으면 탐색하지 않는다(전체 스위트로는 하지 않는다). 창에 이 티켓 하나면 꼬리도 탐색도 없다
out="$(pmv "POST_MERGE_CMD='$FULL'")"
grep -qE '^RESULT=failed in [0-9]+s, covering #11 #12 #13 #14$' <<<"$out" && ! grep -q '^FILE post-merge-14-bisect-' <<<"$out" || fail "재실행 명령 없는 묶음 실패: $out"
out="$(pmw "PM_BASE=$C3; PM_PENDING=\"\$(grep '^14' <<<\"$WIN4\")\"; POST_MERGE_CMD='$FULL'; POST_MERGE_RETRY_CMD='$PROBE'; run_post_merge 14 || true; echo \"RESULT=\$POST_MERGE_RESULT\"; ls .ticket-loop")"
grep -qE '^RESULT=failed on retry in [0-9]+s \(first run failed in [0-9]+s\)$' <<<"$out" && ! grep -q 'bisect' <<<"$out" || fail "창에 이 티켓 하나뿐인 실패: $out"
# 앞 검증의 탐색 결과가 다음 멈춤 사유에 섞이지 않는다
out="$(pmw "PM_BISECT=stale; PM_FIRST_FAILING=x; PM_PENDING=\"$WIN4\"; run_post_merge 14; echo \"B=[\$PM_BISECT][\$PM_FIRST_FAILING]\"")"
grep -qxF 'B=[][]' <<<"$out" || fail "검증마다 이분 탐색 결과를 비우지 않음: $out"
echo "ok  묶어 돌리는 검증 — 결과·창 닫기·처음 실패하는 병합 찾기(이분 탐색)"

# 멈춤 사유: 묶음과 탐색 결과를 적고, 수습이 고치면 다시 검증해 통과로 이어 간다. 루프 끝에 남은 창을 검증한다. 멈춤 기록에 창을 싣는다
rcv() { pmw "PM_BASE=$C0; PM_PENDING=\"$WIN4\"; POST_MERGE_LOG=/l/pm-14.log; POST_MERGE_RETRY_LOG=/l/pm-14-retry.log; POST_MERGE_RESULT=first; $1; rc=0; post_merge_recover 14 || rc=\$?; echo \"RC=\$rc\"; echo \"REASON=\$PM_REASON\"; echo \"RESULT=\$POST_MERGE_RESULT\""; }
out="$(rcv 'PM_BISECT="first failing merge: #13 (PR #23, commit abc1234)"; triage() { echo "TRIAGE $1"; TRIAGE_NOTE=" (no triage: t)"; return 1; }')"
grep -qxF 'REASON=#14: post-merge check failed on the merged main (merges checked together: #11 #12 #13 #14 — first failing merge: #13 (PR #23, commit abc1234)), and again on retry. Check the logs (first run /l/pm-14.log, retry /l/pm-14-retry.log) and the check worktree ('"$W"'/wt). If it looks like a flake, just rerun; otherwise rerun after a fix PR. (no triage: t)' <<<"$out" \
  && grep -qx 'RC=1' <<<"$out" && grep -qx 'TRIAGE post_merge_failed' <<<"$out" || fail "묶음 실패의 멈춤 사유: $out"
out="$(rcv 'PM_PENDING="$(grep "^14" <<<"$PM_PENDING")"; POST_MERGE_RETRY_LOG=; triage() { TRIAGE_NOTE=""; return 1; }')"
grep -qxF 'REASON=#14: post-merge check failed on the merged main. Check the log (/l/pm-14.log) and the check worktree ('"$W"'/wt), then rerun after a fix PR.' <<<"$out" || fail "한 티켓 창의 멈춤 사유가 전과 다름: $out"
out="$(rcv 'triage() { TRIAGE_FIX_PR=99; return 0; }')"
grep -qx 'RC=0' <<<"$out" && grep -qE '^RESULT=first; after triage \(fix PR #99\): passed in [0-9]+s, covering #11 #12 #13 #14$' <<<"$out" || fail "수습 뒤 다시 검증: $out"
out="$(pmw "PM_BASE=$C0; PM_PENDING=\"\$(head -n 2 <<<\"$WIN4\")\"; CUR_PR=99; CUR_STARTED=5; WT_PATH=/old; issue_title() { echo \"제목 \$1\"; }; pm_flush_end; echo \"AFTER=\$(pm_count)|[\$STOP_ISSUE]|\$CUR_PR|\$CUR_TITLE|[\$CUR_STARTED][\$WT_PATH]\"; ls .ticket-loop 2>&1")" || true
grep -qE '^post-merge check at the end of the run: passed in [0-9]+s, covering #11 #12$' <<<"$out" && grep -qxF 'AFTER=0|[]|22|제목 12|[][]' <<<"$out" && grep -qx 'post-merge-12-end.log' <<<"$out" \
  && grep -qxF 'post-merge check for the merged tickets not checked yet (#11 #12)' <<<"$out" || fail "루프 끝에 남은 창 검증: $out"
out="$(pmw "PM_PENDING=\"$WIN4\"; POST_MERGE_CMD='exit 1'; post_merge_recover() { PM_REASON=\"why \$1\"; return 1; }; pm_flush_end")" || true
grep -qx 'DIE why 14' <<<"$out" || fail "루프 끝 검증이 실패하면 창의 마지막 티켓으로 멈춰야 함: $out"
[[ "$(pmw "PM_PENDING=\"$WIN4\"; POST_MERGE=0; pm_flush_end; echo DONE")" == DONE && "$(pmw 'pm_flush_end; echo DONE')" == DONE ]] || fail "검증이 꺼졌거나 창이 비면 루프 끝 검증을 하지 않아야 함"
out="$(pmw "PM_BASE=$C0; PM_PENDING=\"\$(head -n 2 <<<\"$WIN4\")\"; PM_BISECT=b; PM_FIRST_FAILING=$C2; pm_window_json; PM_PENDING=; pm_window_json")"
[[ "$out" == "{\"base\":\"$C0\",\"first_failing_commit\":\"$C2\",\"bisect\":\"b\",\"pending\":[{\"issue\":11,\"pr\":21,\"commit\":\"$C1\"},{\"issue\":12,\"pr\":22,\"commit\":\"$C2\"}],\"spec_complete\":[]}"$'\n'null ]] || fail "멈춤 기록의 창: $out"
grep -qF 'post_merge_worktree: ($pm_wt | str), post_merge_window: $pm_window,' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -qF -- '- 아직 병합 뒤 검증을 통과하지 않은 병합: $(pm_list)' "$KIT/files/scripts/ticket-loop.sh" || fail "멈춤 기록·GitHub 기록에 창이 없음"
# 리포트: 미룬 티켓은 "deferred", 묶음을 돌린 티켓은 덮은 병합을 적고 그 시간은 그 티켓에만 든다
RJQ="$(sed -n "/^read -r -d '' REPORT_JQ <<'JQ'/,/^JQ\$/p" "$KIT/files/scripts/ticket-loop.sh" | sed '1d;$d')"
jq -rn --arg prefix issue- --arg now "2026-10-21 09:00" --argjson spec '{"number":60,"title":"스펙","state":"CLOSED","url":"https://x/60"}' \
  --argjson issues '[{"number":61,"title":"T01: 하나","state":"closed","url":"https://x/61","assignees":0},{"number":62,"title":"T02: 둘","state":"closed","url":"https://x/62","assignees":0}]' \
  --argjson prs '[{"number":71,"title":"P1","body":"","state":"MERGED","url":"https://x/p71","createdAt":"2026-10-21T00:30:00Z","mergedAt":"2026-10-21T00:40:00Z","headRefName":"issue-61-a"},
                  {"number":72,"title":"P2","body":"","state":"MERGED","url":"https://x/p72","createdAt":"2026-10-21T01:30:00Z","mergedAt":"2026-10-21T01:40:00Z","headRefName":"issue-62-b"}]' \
  --argjson recs '[{"spec":60,"issue":61,"title":"T01: 하나","result":"merged","started":"2026-10-21T00:00:00Z","finished":"2026-10-21T00:41:00Z","wall_sec":2460,"impl_sec":1800,"repair_sec":0,"ci_wait_sec":600,"post_merge_sec":0,"repairs":0,"agent":"claude","pr":71,"ci_sec":500,"post_merge":"deferred (1/2 pending)","model":"Opus 5.5"},
                   {"spec":60,"issue":62,"title":"T02: 둘","result":"merged","started":"2026-10-21T01:00:00Z","finished":"2026-10-21T02:31:00Z","wall_sec":5460,"impl_sec":1800,"repair_sec":0,"ci_wait_sec":600,"post_merge_sec":3000,"repairs":0,"agent":"claude","pr":72,"ci_sec":500,"post_merge":"passed in 3000s, covering #61 #62","post_merge_why":"every","post_merge_spec_complete":[60],"model":"Opus 5.5"}]' \
  "$RJQ" > "$W/report.html" || fail "묶음 리포트 jq 실패"
# 검증이 받은 env(#32)는 결과 뒤 괄호에 — 어느 검증이 무거운 쪽이었는지 보인다. 없는 기록(미룬 티켓, 지난 기록)은 전과 같다
grep -F 'https://x/61"' "$W/report.html" | grep -qF '0 repairs · post-merge check deferred (1/2 pending)</div></td><td class="nw">30m</td><td class="nw">10m</td><td class="nw">—</td>' \
  && grep -F 'https://x/62"' "$W/report.html" | grep -qF '0 repairs · post-merge check passed, covering #61 #62 (every, spec #60 complete)</div></td><td class="nw">30m</td><td class="nw">10m</td><td class="nw">50m</td>' \
  && grep -qF '<div class="v">50m</div><div class="l"><span class="dot s-post"></span>Post-merge check</div>' "$W/report.html" && grep -qF 'say "post-merge check deferred"' "$W/report.html" \
  || fail "묶음 리포트: $(grep -F 'https://x/6' "$W/report.html")"
! grep -q 'id="decisions"\|class="flag"\|class="kpi"><div class="v">0</div><div class="l"></div>' "$W/report.html" || fail "리포트: REPORT_DECISIONS_HEADING 이 없는데 사람 확인 필요 목록·표시·KPI 를 그림"
echo "ok  묶어 돌리는 검증 — 멈춤 사유·수습 뒤 검증·루프 끝 검증·멈춤 기록"

# 검증 명령이 받는 env(#32): 왜 도는지(TICKET_LOOP_POST_MERGE_WHY — every·spec_end·run_end)와 이 검증이 덮는 병합이 끝낸 스펙
# (TICKET_LOOP_POST_MERGE_SPEC_COMPLETE, 없으면 빈 값). 재실행·이분 탐색도 첫 실행과 같은 값을 받는다 — 실패한 검증과 같은 조건(같은 DB 등)으로
# 다시 돈다. 받은 값은 검증 로그마다 첫 줄에 남는다
ENVC='echo "env why=[$TICKET_LOOP_POST_MERGE_WHY] spec=[$TICKET_LOOP_POST_MERGE_SPEC_COMPLETE]"'
pm_env_logs() { pmw "PM_BASE=$C0; PM_PENDING=\"$WIN4\"; $1; run_post_merge 14 || true
  for f in .ticket-loop/post-merge-14*.log; do echo \"LOG \$(basename \"\$f\"): \$(head -n 1 \"\$f\") | \$(grep '^env ' \"\$f\" || true)\"; done"; }
out="$(pm_env_logs "PM_WHY_KEY=spec_end; PM_SPEC_COMPLETE=60; POST_MERGE_CMD='$ENVC; $FULL'; POST_MERGE_RETRY_CMD='$ENVC; $PROBE'")"
[[ "$(grep -c '^LOG post-merge-14.*\.log: # ticket-loop: TICKET_LOOP_POST_MERGE_WHY="spec_end" TICKET_LOOP_POST_MERGE_SPEC_COMPLETE="60" | env why=\[spec_end\] spec=\[60\]$' <<<"$out")" == 5 ]] \
  && grep -q '^LOG post-merge-14.log: ' <<<"$out" && grep -q '^LOG post-merge-14-retry.log: ' <<<"$out" && [[ "$(grep -c '^LOG post-merge-14-bisect-' <<<"$out")" == 3 ]] \
  || fail "첫 실행·재실행·이분 탐색이 같은 env 를 받고 로그 첫 줄에 남겨야 함: $out"
out="$(pm_env_logs "POST_MERGE_CMD='$ENVC'")"
grep -qxF 'LOG post-merge-14.log: # ticket-loop: TICKET_LOOP_POST_MERGE_WHY="" TICKET_LOOP_POST_MERGE_SPEC_COMPLETE="" | env why=[] spec=[]' <<<"$out" || fail "값이 없으면 빈 값으로 넘겨야 함: $out"
# 왜 도는지는 pm_due 가 정한다 — 창이 참 every, 스펙 끝 spec_end, 이번 실행의 마지막(--max·번호 지정·남은 대상 없음) run_end, 미루면 비움.
# 창이 차는 조건을 먼저 보므로 POST_MERGE_EVERY=1 이면 스펙을 끝낸 병합도 every 다(그래서 스펙 완료는 따로 넘긴다)
due_key() { pmw "PM_PENDING=\"\$(printf '%s\n' \"$WIN4\" | awk 'NR <= $1')\"; PM_WHY_KEY=stale; $2; pm_due ${3:-12} ${4:-0} || true; echo \"KEY=[\$PM_WHY_KEY]\""; }
[[ "$(due_key 4 : 14)" == 'KEY=[every]' && "$(due_key 1 'POST_MERGE_EVERY=1; CLOSED_SPECS=" 40"' 12 40)" == 'KEY=[every]' && "$(due_key 2 'CLOSED_SPECS=" 40"' 12 40)" == 'KEY=[spec_end]' \
   && "$(due_key 2 'MAX=3; done_count=2')" == 'KEY=[run_end]' && "$(due_key 2 'TICKETS=(11 12 13); TICKET_IDX=2; done_count=2')" == 'KEY=[run_end]' && "$(due_key 2 'PICK="12\tT02\n"')" == $'PICK\nKEY=[run_end]' \
   && "$(due_key 2 'PICK="15\tT05\n"')" == $'PICK\nKEY=[]' && "$(due_key 0 'CLOSED_SPECS=" 40"' 12 40)" == 'KEY=[]' ]] \
  || fail "pm_due 의 이유 키: $(due_key 4 : 14) $(due_key 1 'POST_MERGE_EVERY=1; CLOSED_SPECS=" 40"' 12 40) $(due_key 2 'CLOSED_SPECS=" 40"' 12 40) $(due_key 2 'MAX=3; done_count=2') $(due_key 2 'PICK="12\tT02\n"') $(due_key 2 'PICK="15\tT05\n"')"
# 스펙을 끝낸 병합(이번 실행이 스펙 이슈를 닫음 — CLOSED_SPECS)은 창에 적힌다. 같은 스펙은 한 번, 스펙이 없거나(0) 안 끝났으면 적지 않는다.
# 창과 함께 저장돼, 스펙 끝의 검증이 실패해 멈춘 뒤 다시 실행한 루프의 검증도 같은 값을 받는다. 통과하면 비우고, 그 검증이 받은 스펙은 이번
# 실행에서 다시 적지 않는다(창이 빈 채 닫힌 스펙은 아래 #34 절). 0.9.16 의 상태 파일(spec_complete 없음)은 빈 값으로 읽는다
out="$(pmw "pm_add 11 21 $C1; CLOSED_SPECS=' 40 41'; pm_spec_closed 0; pm_spec_closed 39; pm_spec_closed 40; pm_spec_closed 40; pm_spec_closed 41
  echo \"S=[\$PM_SPEC_COMPLETE]\"; jq -c .spec_complete \"\$PM_STATE_FILE\"
  PM_SPEC_COMPLETE=; PM_PENDING=; pm_load; echo \"LOADED=[\$PM_SPEC_COMPLETE]|\$(pm_list)\"; pm_window_json | jq -c .spec_complete
  pm_passed $C4; echo \"PASSED=[\$PM_SPEC_COMPLETE]\"; jq -c .spec_complete \"\$PM_STATE_FILE\"
  pm_spec_closed 40; echo \"EMPTY=[\$PM_SPEC_COMPLETE]\"
  printf '%s' '{\"base\":null,\"pending\":[{\"issue\":11,\"pr\":21,\"commit\":\"$C1\"}]}' > \"\$PM_STATE_FILE\"; PM_SPEC_COMPLETE=x; pm_load; echo \"OLD=[\$PM_SPEC_COMPLETE]|\$(pm_list)\"")"
[[ "$out" == $'S=[40 41]\n[40,41]\nLOADED=[40 41]|#11\n[40,41]\nPASSED=[]\n[]\nEMPTY=[]\nOLD=[]|#11' ]] || fail "창에 적는 스펙 완료(저장·읽기·통과·빈 창·지난 상태 파일): $out"
# 검증이 꺼진 실행(--skip-post-merge)은 창을 건드리지 않는다 — 루프 끝(메인)에서도 부르므로
[[ "$(pmw "pm_add 11 21 $C1; POST_MERGE=0; CLOSED_SPECS=' 40'; pm_spec_closed 40; echo \"S=[\$PM_SPEC_COMPLETE]\"")" == 'S=[]' ]] || fail "검증이 꺼졌는데 창에 스펙 완료를 적음"
# 루프 끝 검증은 run_end 와 창에 적힌 스펙을 받는다(지난 실행이 스펙 끝 검증에서 멈추며 남긴 창이면 그 스펙). 수습 뒤 재검증은 실패한 검증과 같은 값
out="$(pmw "PM_BASE=$C0; PM_PENDING=\"\$(head -n 2 <<<\"$WIN4\")\"; PM_SPEC_COMPLETE=40; PM_WHY_KEY=every; POST_MERGE_CMD='$ENVC'; issue_title() { echo t; }
  pm_flush_end 2>/dev/null; grep '^env ' .ticket-loop/post-merge-12-end.log")"
[[ "$out" == 'env why=[run_end] spec=[40]' ]] || fail "루프 끝 검증의 env: $out"
out="$(pmw "PM_BASE=$C0; PM_PENDING=\"$WIN4\"; PM_WHY_KEY=spec_end; PM_SPEC_COMPLETE=40; POST_MERGE_CMD='$ENVC'; POST_MERGE_LOG=/l/pm-14.log; POST_MERGE_RETRY_LOG=; POST_MERGE_RESULT=first
  triage() { return 0; }; post_merge_recover 14 2>/dev/null; grep '^env ' .ticket-loop/post-merge-14-after-triage.log")"
[[ "$out" == 'env why=[spec_end] spec=[40]' ]] || fail "수습 뒤 재검증의 env 가 실패한 검증과 다름: $out"
# 넘긴 값은 티켓 기록에도 남는다(record_ticket) — 통과하면 창의 스펙 완료는 비지만 기록할 값은 남아야 한다
out="$(pmw "PM_BASE=$C0; PM_PENDING=\"$WIN4\"; PM_WHY_KEY=spec_end; PM_SPEC_COMPLETE=40; run_post_merge 14 2>/dev/null; echo \"REC=\$POST_MERGE_WHY|\$POST_MERGE_SPEC_COMPLETE|[\$PM_SPEC_COMPLETE]\"")"
[[ "$out" == 'REC=spec_end|40|[]' ]] || fail "기록할 env 값을 남기지 않음: $out"
echo "ok  병합 뒤 검증 env — 첫 실행·재실행·이분 탐색에 같은 값, 검증 로그 첫 줄"

# 검증할 병합이 남지 않은 채 스펙이 닫힐 때(#34): POST_MERGE_EVERY=1 이면 병합마다 검증이 통과해 창이 빈다. 그 뒤 루프 끝에서 처음 닫힌 스펙
# (사람이 마지막 티켓을 닫음·하위 이슈 반영 지연)은 그 번호를 받는 검증이 없었다. 이번 실행이 닫은 스펙에 그 번호를 싣고 통과한 검증이 없으면
# 창이 비어 있어도 루프 끝에서 기본 브랜치 끝으로 한 번 돈다 — spec_end 와 그 스펙 번호. 로그·멈춤 이슈는 스펙 이슈다
out="$(pmw "PM_BASE=$C4; STOP_ISSUE=; POST_MERGE_CMD='$ENVC'; issue_title() { echo \"스펙 \$1\"; }; CLOSED_SPECS=' 40'; pm_spec_closed 40
  pm_flush_end; echo \"AFTER=[\$STOP_ISSUE]|[\$PM_SPEC_COMPLETE]|\$(jq -c .spec_complete \"\$PM_STATE_FILE\")\"; grep '^env ' .ticket-loop/post-merge-40-end.log")" || true
grep -qxF 'post-merge check for the completed spec #40 — no passed check has covered it yet' <<<"$out" && grep -qE '^post-merge check at the end of the run: passed in [0-9]+s$' <<<"$out" \
  && grep -qxF 'AFTER=[]|[]|[]' <<<"$out" && grep -qxF 'env why=[spec_end] spec=[40]' <<<"$out" || fail "창이 빈 채 닫힌 스펙의 루프 끝 검증: $out"
# 이번 실행에서 그 번호를 싣고 통과한 검증(스펙의 마지막 병합 뒤 검증)이 있었으면 루프 끝에 다시 돌지 않는다
out="$(pmw "PM_BASE=$C0; PM_PENDING=\"$WIN4\"; STOP_ISSUE=; POST_MERGE_CMD='$ENVC'; CLOSED_SPECS=' 40'; pm_spec_closed 40; run_post_merge 14 2>/dev/null
  pm_spec_closed 40; pm_flush_end; echo \"AFTER=[\$PM_SPEC_COMPLETE]\"; ls .ticket-loop")"
[[ "$out" == $'AFTER=[]\npost-merge-14.log' ]] || fail "그 스펙 번호를 싣고 통과한 검증이 있었는데 루프 끝에 또 돎: $out"
# 실패하면 무인 수습을 거쳐 스펙 이슈로 멈춘다(앞 티켓의 PR 은 싣지 않는다). 스펙 완료는 창이 비어도 상태 파일에 남아 다시 실행한 루프가 같은 번호로
# 다시 돌고, 수습 세션이 읽는 멈춤 기록의 창(post_merge_window)에도 실린다
out="$(pmw "PM_BASE=$C4; STOP_ISSUE=; CUR_PR=99; POST_MERGE_CMD='exit 1'; issue_title() { echo \"스펙 \$1\"; }; CLOSED_SPECS=' 40'; pm_spec_closed 40
  triage() { echo \"TRIAGE \$1 [\$STOP_ISSUE] [\$CUR_PR] \$CUR_TITLE | \$(pm_window_json)\"; TRIAGE_NOTE=' (no triage: t)'; return 1; }
  die() { echo \"DIE \$*\"; jq -c . \"\$PM_STATE_FILE\"; exit 7; }; pm_flush_end 2>/dev/null")" || true
grep -qxF "TRIAGE post_merge_failed [40] [] 스펙 40 | {\"base\":\"$C4\",\"first_failing_commit\":null,\"bisect\":null,\"pending\":[],\"spec_complete\":[40]}" <<<"$out" \
  && grep -qxF "DIE #40: post-merge check failed on the merged main (spec-end check for spec #40 — no merge was left unchecked). Check the log ($W/repo/.ticket-loop/post-merge-40-end.log) and the check worktree ($W/wt), then rerun after a fix PR. (no triage: t)" <<<"$out" \
  && grep -qxF "{\"base\":\"$C4\",\"pending\":[],\"spec_complete\":[40]}" <<<"$out" \
  || fail "창이 빈 스펙 끝 검증의 실패(수습·멈춤 이슈·상태 파일·멈춤 기록의 창): $out"
# 그 뒤 다시 실행: 스펙 이슈는 이미 닫혀 이번 실행의 CLOSED_SPECS 에 들지 않지만 상태 파일의 스펙 완료로 같은 검증이 돌고, 통과하면 비운다.
# 검증이 꺼진 실행(--skip-post-merge)은 돌리지도 비우지도 않는다
st="{\"base\":\"$C4\",\"pending\":[],\"spec_complete\":[40]}"
out="$(pmw "STOP_ISSUE=; POST_MERGE_CMD='$ENVC'; issue_title() { echo t; }; printf '%s' '$st' > \"\$PM_STATE_FILE\"; pm_load; pm_spec_closed 40
  pm_flush_end 2>/dev/null; grep '^env ' .ticket-loop/post-merge-40-end.log; jq -c .spec_complete \"\$PM_STATE_FILE\"")"
[[ "$out" == $'env why=[spec_end] spec=[40]\n[]' ]] || fail "멈춘 뒤 다시 실행한 루프의 스펙 끝 검증: $out"
out="$(pmw "POST_MERGE=0; printf '%s' '$st' > \"\$PM_STATE_FILE\"; pm_load; pm_flush_end; jq -c .spec_complete \"\$PM_STATE_FILE\"")"
[[ "$out" == '[40]' ]] || fail "검증이 꺼진 실행이 스펙 끝 검증을 돌리거나 비움: $out"
echo "ok  창이 빈 채 닫힌 스펙의 루프 끝 검증(#34)"

# 같은 트리면 병합 뒤 검증을 건너뛴다(POST_MERGE_SKIP_SAME_TREE=1, #73): 루프는 직렬이라 PR head 는 병합 직전 기본 브랜치 위에 있고, 그 트리를 CI 가
# 방금 통과했다. 창의 마지막 병합의 CI 확인 head(창의 넷째 칸) 트리가 검증할 끝의 트리와 같고 스펙 완료가 없으면 검증 명령·정리·포트 대기 없이
# 통과로 다룬다 — 창을 닫고 끝이 다음 창의 시작. 트리가 다르거나(CI 뒤 push·사람의 병합), CI 확인 head 가 없거나(CI 없는 병합·지난 상태 파일),
# 스펙 끝·수습 뒤 재검증이면 돌고 왜 도는지 한 줄을 남긴다. 설정이 꺼졌으면 전과 같다
tree7() { git -C "$W/repo" rev-parse "$1^{tree}" | cut -c1-7; }
CH4="$(git -C "$W/repo" -c user.name=t -c user.email=t@t commit-tree "$C4^{tree}" -p "$C3" -m 'PR #24 head')"    # 병합된 끝(C4)과 트리가 같은 PR head
CHX="$(git -C "$W/repo" -c user.name=t -c user.email=t@t commit-tree "$C3^{tree}" -p "$C3" -m 'PR #24 head')"    # CI 뒤에 push 가 끼어 병합된 끝과 트리가 다른 head
CH3="$(git -C "$W/repo" -c user.name=t -c user.email=t@t commit-tree "$C3^{tree}" -p "$C2" -m 'PR #23 head')"    # #13 의 PR head — 그 뒤 사람이 #14 를 병합했다
WIN4CI="$(printf '11\t21\t%s\t\n12\t22\t%s\t\n13\t23\t%s\t\n14\t24\t%s\t%s' "$C1" "$C2" "$C3" "$C4" "$CH4")"
same() { pmw "PM_BASE=$C0; POST_MERGE_SKIP_SAME_TREE=1; PM_PENDING=\"$WIN4CI\"; POST_MERGE_CMD='touch \"\$W/ran\"'; rm -f \"\$W/ran\"; $1; rc=0; run_post_merge 14 \${TAG:-} || rc=\$?
  echo \"RC=\$rc\"; echo \"RESULT=\$POST_MERGE_RESULT\"; echo \"WIN=\$PM_BASE|\$(pm_count)\"; echo \"HEAD=\$(git -C \"\$W/wt\" rev-parse HEAD)\"; echo \"PH=\$PH_POST\"
  [[ -e \"\$W/ran\" ]] && echo RAN || echo NOT-RAN; { ls .ticket-loop 2>/dev/null || true; } | sed 's/^/FILE /'"; }
out="$(same :)"
grep -qxF "RESULT=skipped — tree identical to CI-verified head $(s7 "$CH4") of PR #24, covering #11 #12 #13 #14" <<<"$out" \
  && grep -qxF "#14: post-merge check skipped — tree identical to CI-verified head $(s7 "$CH4") of PR #24, covering #11 #12 #13 #14" <<<"$out" \
  && grep -qx 'RC=0' <<<"$out" && grep -qx NOT-RAN <<<"$out" && grep -qxF "WIN=$C4|0" <<<"$out" && grep -qxF "HEAD=$C4" <<<"$out" && grep -qx 'PH=0' <<<"$out" \
  && ! grep -q '^FILE post-merge-14' <<<"$out" && ! grep -q 'post-merge check runs\|post-merge check started\|cleaned the check worktree' <<<"$out" \
  || fail "#73: 같은 트리면 건너뛰고 통과로 다뤄야 함: $out"
pmw "POST_MERGE_SKIP_SAME_TREE=1; PM_BASE=$C0; PM_PENDING=\"$WIN4CI\"; run_post_merge 14 2>/dev/null; jq -c . \"\$PM_STATE_FILE\"" | grep -qxF "{\"base\":\"$C4\",\"pending\":[],\"spec_complete\":[]}" \
  || fail "#73: 건너뛴 뒤 상태 파일의 base 가 기본 브랜치 끝이 아님"
# 창에 이 티켓 하나면 꼬리 없이. 루프 끝 검증(-end)도 같은 규칙이다
out="$(same "PM_PENDING=\"\$(tail -n 1 <<<\"$WIN4CI\")\"")"
grep -qxF "RESULT=skipped — tree identical to CI-verified head $(s7 "$CH4") of PR #24" <<<"$out" || fail "#73: 창에 그 티켓 하나일 때의 건너뜀: $out"
out="$(pmw "POST_MERGE_SKIP_SAME_TREE=1; PM_BASE=$C0; PM_PENDING=\"$WIN4CI\"; POST_MERGE_CMD='exit 1'; issue_title() { echo t; }; pm_flush_end")"
grep -qxF "post-merge check at the end of the run: skipped — tree identical to CI-verified head $(s7 "$CH4") of PR #24, covering #11 #12 #13 #14" <<<"$out" || fail "#73: 루프 끝 검증의 건너뜀: $out"
# 돌리는 경우 — 각각 왜 도는지 한 줄
runs() { grep -qx RAN <<<"$1" && grep -qE '^RESULT=passed in [0-9]+s' <<<"$1" && grep -qxF "#14: post-merge check runs — $2 (POST_MERGE_SKIP_SAME_TREE=1)" <<<"$1"; }
out="$(same "PM_PENDING=\"\$(sed '\$d' <<<\"$WIN4CI\"; printf '14\t24\t%s\t%s' $C4 $CHX)\"")"
runs "$out" "tree $(tree7 "$C4") of main at $(s7 "$C4") differs from tree $(tree7 "$C3") of CI-verified head $(s7 "$CHX") of PR #24" || fail "#73: CI 뒤 push 로 트리가 다른데 돌지 않음: $out"
out="$(pmv "POST_MERGE_SKIP_SAME_TREE=1; PM_PENDING=\"\$(head -n 2 <<<\"$WIN4CI\"; printf '13\t23\t%s\t%s' $C3 $CH3)\"; POST_MERGE_CMD='echo ran > \"\$W/ran\"'; rm -f \"\$W/ran\"; run_post_merge 13 || true; [[ -e \"\$W/ran\" ]] && echo RAN")"
grep -qx RAN <<<"$out" && grep -qxF "#13: post-merge check runs — tree $(tree7 "$C4") of main at $(s7 "$C4") differs from tree $(tree7 "$C3") of CI-verified head $(s7 "$CH3") of PR #23 (POST_MERGE_SKIP_SAME_TREE=1)" <<<"$out" \
  || fail "#73: 마지막 루프 병합 뒤 사람의 병합이 끼었는데 돌지 않음: $out"
ENVC73='touch "$W/ran"; echo "env spec=[$TICKET_LOOP_POST_MERGE_SPEC_COMPLETE]"'
out="$(same "PM_SPEC_COMPLETE=40; PM_WHY_KEY=every; POST_MERGE_CMD='$ENVC73'")"
runs "$out" "spec #40 complete — spec-end checks always run" && [[ "$(grep -h '^env ' "$W/repo/.ticket-loop/post-merge-14.log")" == 'env spec=[40]' ]] || fail "#73: 스펙 끝은 트리가 같아도 돌아야 함: $out"
out="$(same "PM_PENDING=\"$WIN4\"")"
runs "$out" "no CI-verified head for the last merge #14 (PR #24) — merged without CI checks or outside the loop, or queued while the setting was off" || fail "#73: 마지막 병합에 CI 확인 head 가 없는데(CI 없는 PR) 돌지 않음: $out"
out="$(same "TAG=-after-triage")"
runs "$out" "re-checks after triage always run" && grep -q '^FILE post-merge-14-after-triage.log$' <<<"$out" || fail "#73: 수습 뒤 재검증은 늘 돌아야 함: $out"
out="$(same "POST_MERGE_SKIP_SAME_TREE=0")"
grep -qx RAN <<<"$out" && grep -qE '^RESULT=passed in [0-9]+s, covering #11 #12 #13 #14$' <<<"$out" && ! grep -q 'post-merge check runs —' <<<"$out" || fail "#73: 설정이 꺼졌으면 전과 같아야 함: $out"
# CI 확인 head 가 로컬에 없으면(브랜치가 지워짐) origin 에서 받아 오고, 그래도 없으면 GitHub API 로 트리를 읽는다. 둘 다 안 되면 돈다
git clone -q "$W/origin.git" "$W/other" 2>/dev/null
CHO="$(git -C "$W/other" -c user.name=t -c user.email=t@t commit-tree "$C4^{tree}" -p "$C3" -m 'PR #24 head (origin only)')"; git -C "$W/other" push -q origin "$CHO:refs/heads/pr-24" 2>/dev/null
! git -C "$W/repo" cat-file -e "$CHO" 2>/dev/null || fail "#73 픽스처: origin 에만 있어야 할 커밋이 로컬에 있음"
out="$(same "PM_PENDING=\"\$(sed '\$d' <<<\"$WIN4CI\"; printf '14\t24\t%s\t%s' $C4 $CHO)\"")"
grep -qxF "RESULT=skipped — tree identical to CI-verified head $(s7 "$CHO") of PR #24, covering #11 #12 #13 #14" <<<"$out" || fail "#73: 로컬에 없는 CI 확인 head 를 origin 에서 받아 비교하지 않음: $out"
GONE=0123456789abcdef0123456789abcdef01234567
out="$(same "PM_PENDING=\"\$(sed '\$d' <<<\"$WIN4CI\"; printf '14\t24\t%s\t%s' $C4 $GONE)\"; gh() { echo \"GH \$*\" > \"\$W/gh-call\"; echo $(git -C "$W/repo" rev-parse "$C4^{tree}"); }")"
grep -qxF "RESULT=skipped — tree identical to CI-verified head $(s7 "$GONE") of PR #24, covering #11 #12 #13 #14" <<<"$out" && [[ "$(cat "$W/gh-call")" == "GH api repos/o/r/git/commits/$GONE --jq .tree.sha" ]] \
  || fail "#73: 받아 오지 못한 CI 확인 head 의 트리를 GitHub API 로 읽지 않음: $out"
out="$(same "PM_PENDING=\"\$(sed '\$d' <<<\"$WIN4CI\"; printf '14\t24\t%s\t%s' $C4 $GONE)\"; gh() { return 1; }")"
runs "$out" "could not read the tree of CI-verified head $(s7 "$GONE") of PR #24" || fail "#73: CI 확인 head 의 트리를 못 읽었는데 돌지 않음: $out"
# 창의 넷째 칸은 상태 파일의 pending[].ci_head 로 저장·읽힌다(없으면 그 필드를 쓰지 않는다). 그 필드가 없는 지난 상태 파일은 빈 칸으로 읽어 검증이 돈다
out="$(pmw "pm_add 13 23 $C3; pm_add 14 24 $C4 $CH4; jq -c .pending \"\$PM_STATE_FILE\"; PM_PENDING=; pm_load; tr '\t\n' '^\$' <<<\"\$PM_PENDING\"; echo
  echo \"DESC=\$(pm_describe $C4 \"\$W/repo\")\"; pm_window_json | jq -c .pending")"
[[ "$out" == "[{\"issue\":13,\"pr\":23,\"commit\":\"$C3\"},{\"issue\":14,\"pr\":24,\"commit\":\"$C4\",\"ci_head\":\"$CH4\"}]"$'\n'"13^23^$C3\$14^24^$C4^$CH4\$"$'\n'"DESC=#14 (PR #24, commit $(s7 "$C4"))"$'\n'"[{\"issue\":13,\"pr\":23,\"commit\":\"$C3\"},{\"issue\":14,\"pr\":24,\"commit\":\"$C4\"}]" ]] \
  || fail "#73: 창의 CI 확인 head 저장·읽기: $out"
out="$(pmw "POST_MERGE_SKIP_SAME_TREE=1; printf '%s' '{\"base\":\"$C0\",\"pending\":[{\"issue\":14,\"pr\":24,\"commit\":\"$C4\"}],\"spec_complete\":[]}' > \"\$PM_STATE_FILE\"; pm_load; rc=0; run_post_merge 14 || rc=\$?; echo \"RC=\$rc RESULT=\$POST_MERGE_RESULT\"")"
grep -qE '^RC=0 RESULT=passed in [0-9]+s$' <<<"$out" && grep -qF '#14: post-merge check runs — no CI-verified head for the last merge #14 (PR #24)' <<<"$out" || fail "#73: ci_head 없는 지난 상태 파일: $out"
# CI 확인 head: 체크를 보기 전과 통과한 뒤의 PR head 가 같을 때만 남긴다. 설정이나 검증이 꺼졌으면 head 를 읽지 않는다
sed -n '/^CI_HEAD=""$/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$W/cihead.sh"
grep -q '^ci_passed_at_head() {' "$W/cihead.sh" || fail "ci_passed_at_head 를 찾지 못함"
cih() { POST_MERGE_SKIP_SAME_TREE="$1" POST_MERGE="$2" HEADS="$3" CIRC="$4" FN="$W/cihead.sh" CNT="$W/cih-reads" bash -c '
  set -euo pipefail; source "$FN"; log() { shift; echo "LOG $*"; }; echo 0 > "$CNT"
  pr_head_sha() { local k hs; k="$(cat "$CNT")"; echo $((k + 1)) > "$CNT"; read -r -a hs <<<"$HEADS"; echo "${hs[$k]:-}"; }
  ci_passed() { return "$CIRC"; }
  rc=0; ci_passed_at_head 7 || rc=$?; echo "RC=$rc CI_HEAD=[$CI_HEAD] READS=$(cat "$CNT")"' 2>&1; }
[[ "$(cih 1 1 "$CH4 $CH4" 0)" == "RC=0 CI_HEAD=[$CH4] READS=2" && "$(cih 1 1 "$CH4 $CH4" 1)" == 'RC=1 CI_HEAD=[] READS=1' \
   && "$(cih 0 1 "$CH4 $CH4" 0)" == 'RC=0 CI_HEAD=[] READS=0' && "$(cih 0 1 "$CH4 $CH4" 1)" == 'RC=1 CI_HEAD=[] READS=0' && "$(cih 1 0 "$CH4 $CH4" 0)" == 'RC=0 CI_HEAD=[] READS=0' \
   && "$(cih 1 1 "$CH4 $CHX" 0)" == "LOG PR #7: could not pin the head CI passed on ($(s7 "$CH4") before the checks, $(s7 "$CHX") after) — the post-merge check will not be skipped for this merge"$'\n''RC=0 CI_HEAD=[] READS=2' \
   && "$(cih 1 1 "" 0)" == 'LOG PR #7: could not pin the head CI passed on (? before the checks, ? after) — the post-merge check will not be skipped for this merge'$'\n''RC=0 CI_HEAD=[] READS=2' ]] \
  || fail "#73: CI 확인 head 기록: $(cih 1 1 "$CH4 $CH4" 0) / $(cih 1 1 "$CH4 $CHX" 0) / $(cih 0 1 "$CH4 $CH4" 0)"
# run_ticket 연결: CI 확인은 ci_passed_at_head 로, 창에는 그 head 를 넣는다. CI 가 붙지 않는 PR 은 head 를 비운다(병합 뒤에 headRefOid 를 다시 묻지 않는다)
rt="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh")"
grep -qF '    if ci_passed_at_head "${pr}"; then' <<<"$rt" && ! grep -qE '(^|[^_])ci_passed "\$\{pr\}"' <<<"$rt" \
  && grep -qF "pm_add \"\${n}\" \"\${pr}\" \"\$(gh pr view \"\${pr}\" --json mergeCommit -q '.mergeCommit.oid // empty' 2>/dev/null || true)\" \"\$CI_HEAD\"" <<<"$rt" \
  && grep -qF '      ci_sec=-1; CI_HEAD=""' <<<"$rt" && ! grep -q 'headRefOid' <<<"$rt" \
  || fail "#73: run_ticket 이 CI 확인 head 를 창에 넣지 않음"
# 값 검사: 0·1(없으면 0)만, 그 밖은 시작 전에 종료 코드 2
samec() { sed -n '/^\[\[ "$POST_MERGE_SKIP_SAME_TREE" =~/p' "$KIT/files/scripts/ticket-loop.sh" | POST_MERGE_SKIP_SAME_TREE="$1" bash 2>&1; }
[[ -z "$(samec 0)" && -z "$(samec 1)" ]] && grep -qxF "POST_MERGE_SKIP_SAME_TREE must be 0 or 1 (got 'yes')" <<<"$(samec yes)" && grep -q "got '01'" <<<"$(samec 01)" \
  && grep -qxF 'POST_MERGE_SKIP_SAME_TREE="${POST_MERGE_SKIP_SAME_TREE:-0}"' "$KIT/files/scripts/ticket-loop.sh" || fail "#73: POST_MERGE_SKIP_SAME_TREE 값 검사: [$(samec yes)]"
(cd "$T" && POST_MERGE_SKIP_SAME_TREE=yes bash scripts/ticket-loop.sh --dry-run >/dev/null 2>&1) && fail "POST_MERGE_SKIP_SAME_TREE=yes 인데 실행됨" || [[ $? -eq 2 ]] || fail "POST_MERGE_SKIP_SAME_TREE=yes 종료 코드가 2 가 아님"
# 리포트: 건너뛴 결과는 통과·deferred·skipped 와 다른 문구로 나오고 병합 뒤 검증 시간은 0(—)
jq -rn --arg prefix issue- --arg now "2026-10-21 09:00" --argjson spec '{"number":60,"title":"스펙","state":"CLOSED","url":"https://x/60"}' \
  --argjson issues '[{"number":61,"title":"T01: 하나","state":"closed","url":"https://x/61","assignees":0}]' \
  --argjson prs '[{"number":71,"title":"P1","body":"","state":"MERGED","url":"https://x/p71","createdAt":"2026-10-21T00:30:00Z","mergedAt":"2026-10-21T00:40:00Z","headRefName":"issue-61-a"}]' \
  --argjson recs '[{"spec":60,"issue":61,"title":"T01: 하나","result":"merged","started":"2026-10-21T00:00:00Z","finished":"2026-10-21T00:41:00Z","wall_sec":2460,"impl_sec":1800,"repair_sec":0,"ci_wait_sec":600,"post_merge_sec":0,"repairs":0,"agent":"claude","pr":71,"ci_sec":500,"post_merge":"skipped — tree identical to CI-verified head abc1234 of PR #71","post_merge_why":"run_end","model":"Opus 5.5"}]' \
  "$RJQ" > "$W/report73.html" || fail "#73 리포트 jq 실패"
grep -F 'https://x/61"' "$W/report73.html" | grep -qF '0 repairs · post-merge check skipped — tree identical to CI-verified head abc1234 of PR #71 (run_end)</div></td><td class="nw">30m</td><td class="nw">10m</td><td class="nw">—</td>' \
  || fail "#73 리포트: $(grep -F 'https://x/61' "$W/report73.html")"
# Slack 의 티켓 완료 알림에도 건너뛴 것이 보인다(돌린 검증은 전처럼 적지 않는다)
grep -qF 'notify "Ticket done" "#${n} ${title} — PR #${pr}, $(( ($(date +%s) - started_at) / 60 ))m${PM_SKIP:+, post-merge check ${PM_SKIP}}" done' "$KIT/files/scripts/ticket-loop.sh" \
  && sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" | grep -q '^  PM_SKIP=""   # ' \
  || fail "#73: 티켓 완료 알림에 건너뛴 병합 뒤 검증이 없음"
echo "ok  같은 트리면 병합 뒤 검증 건너뛰기(#73) — 건너뜀·트리 다름·사람의 병합·스펙 끝·CI 없음·수습 뒤·지난 상태 파일·CI 확인 head"

# 검증 워크트리 정리(#48): 검증 하나가 시작할 때마다 검증 워크트리를 기본 브랜치 끝 그대로 되돌린다 — 추적 파일의 수정은 버리고, 추적 안 된
# 파일·무시된 파일(중첩 git 저장소·빈 디렉터리 포함)은 지운다. POST_MERGE_KEEP(.gitignore 꼴)에 맞는 것만 남기고, POST_MERGE_COPY 는 그 뒤에 놓는다.
# 2026-11 rsrehab/rental-portal 실측(#47) — 재사용하는 검증 워크트리에 .next/dev/cache 가 검증마다 쌓여 57GB 가 됐다.
# 픽스처는 .gitignore(.next/ node_modules/ .env.local)와 app.txt 를 커밋한 저장소다. 검증 워크트리는 호출 사이에 남는다(아래 순서대로 이어 쓴다)
K="$(cd "$T" && pwd -P)/pmclean"; mkdir -p "$K"
git -C "$K" init -q --bare origin.git
git clone -q "$K/origin.git" "$K/repo" 2>/dev/null
printf '.next/\nnode_modules/\n.env.local\n' > "$K/repo/.gitignore"; echo v1 > "$K/repo/app.txt"
git -C "$K/repo" add -A; git -C "$K/repo" -c user.name=t -c user.email=t@t commit -q -m init; git -C "$K/repo" push -q origin HEAD:main 2>/dev/null
pmk() { PMW_DIR="$K" pmw "$1"; }
# 지난 검증이 남기는 것: 무시된 캐시(.next/cache 흉내)·의존성 디렉터리·추적 안 된 파일·빈 디렉터리·중첩 git 저장소·추적 파일 수정
DIRTY='mkdir -p .next/cache/turbopack node_modules/dep empty/dir && echo c > .next/cache/turbopack/blob && echo d > node_modules/dep/index.js && echo u > stray.txt && git init -q nested && echo edited > app.txt'
# 검증 명령이 시작할 때 보는 것: 최상위 항목, app.txt, git 이 보는 수정·추적 안 된·무시된 경로
SEE='echo "LS $(LC_ALL=C ls -A | tr "\n" " ")"; echo "APP $(cat app.txt)"; git status --porcelain --ignored | sed "s/^/ST /"'
# 처음 만드는 검증은 지울 것이 없어 정리 줄 없이 지금처럼 돈다. 그다음 검증은 지난 검증이 남긴 것을 모두 지우고 기본 브랜치 끝에서 돈다
out="$(pmk "POST_MERGE_CMD='$DIRTY'; run_post_merge 1 || true; POST_MERGE_CMD='$SEE'; run_post_merge 2 || true; echo \"RESULT=\$POST_MERGE_RESULT\"; cat .ticket-loop/post-merge-2.log")" || true
grep -qE '^#1: post-merge check passed in [0-9]+s$' <<<"$out" && ! grep -q '^#1: cleaned' <<<"$out" || fail "검증 워크트리를 처음 만드는 검증에 정리 줄이 있거나 통과하지 않음: $out"
grep -qxF '#2: cleaned the check worktree — removed 5 untracked or ignored paths' <<<"$out" \
  && [[ "$(grep -n '^#2: cleaned the check worktree' <<<"$out" | cut -d: -f1)" -lt "$(grep -n '^#2: post-merge check started' <<<"$out" | cut -d: -f1)" ]] \
  || fail "정리로 지운 것이 있는데 검증 시작 줄 앞에 정리 줄이 없음: $out"
grep -qxF 'LS .git .gitignore app.txt ' <<<"$out" && grep -qxF 'APP v1' <<<"$out" && ! grep -q '^ST ' <<<"$out" && grep -qE '^RESULT=passed in [0-9]+s$' <<<"$out" \
  || fail "두 번째 검증이 기본 브랜치 끝 그대로의 워크트리에서 돌지 않음(남은 것·수정이 보임): $out"
# POST_MERGE_KEEP 에 맞는 것만 남는다 — 공백 구분 .gitignore 꼴(슬래시 없으면 어느 깊이든, / 로 시작하면 루트만). 정리 줄에 남긴 패턴을 적는다
out="$(pmk "POST_MERGE_CMD='$DIRTY'; run_post_merge 3 2>/dev/null || true; POST_MERGE_KEEP='node_modules /stray.txt'; POST_MERGE_CMD='$SEE; cat node_modules/dep/index.js'; run_post_merge 4 || true; cat .ticket-loop/post-merge-4.log")" || true
grep -qxF '#4: cleaned the check worktree — removed 3 untracked or ignored paths (kept POST_MERGE_KEEP: node_modules /stray.txt)' <<<"$out" \
  && grep -qxF 'LS .git .gitignore app.txt node_modules stray.txt ' <<<"$out" && grep -qxF 'APP v1' <<<"$out" && grep -qx d <<<"$out" \
  && [[ "$(grep '^ST ' <<<"$out" | sort | tr '\n' '|')" == 'ST !! node_modules/|ST ?? stray.txt|' ]] \
  || fail "POST_MERGE_KEEP 에 맞는 것만 남기지 않음: $out"
# 기본 브랜치가 앞으로 가며 지난 검증이 고쳐 둔 추적 파일을 바꿔도 체크아웃이 실패하지 않는다(강제 — 전에는 post_merge_failed 로 멈췄다).
# 명령은 새 끝의 내용을 본다
out="$(pmk "POST_MERGE_CMD='$DIRTY'; run_post_merge 5 2>/dev/null || true
  echo v2 > app.txt; git -c user.name=t -c user.email=t@t commit -q -am v2; git push -q origin HEAD:main 2>/dev/null
  POST_MERGE_CMD='$SEE'; run_post_merge 6 || true; echo \"RESULT=\$POST_MERGE_RESULT\"; cat .ticket-loop/post-merge-6.log")" || true
grep -qxF 'APP v2' <<<"$out" && ! grep -q '^ST ' <<<"$out" && grep -qE '^RESULT=passed in [0-9]+s$' <<<"$out" || fail "지난 검증이 고친 추적 파일을 기본 브랜치가 바꾸면 체크아웃이 실패하거나 옛 내용으로 돈다: $out"
echo "ok  검증 워크트리 정리 — 지난 검증이 남긴 것·추적 파일 수정을 지우고 기본 브랜치 끝에서, POST_MERGE_KEEP 만 남긴다(#48)"
# POST_MERGE_COPY 는 정리 뒤에 놓인다 — 명령이 시작할 때 메인 체크아웃의 그 파일이 있다. 메인 체크아웃에서 지우면 검증 워크트리에도 옛 사본이 남지 않는다
echo secret > "$K/repo/.env.local"
out="$(pmk "POST_MERGE_COPY=.env.local; POST_MERGE_CMD='$DIRTY && echo stale > .env.local'; run_post_merge 7 2>/dev/null || true; POST_MERGE_CMD='cat .env.local; $SEE'; run_post_merge 8 || true; cat .ticket-loop/post-merge-8.log
  rm .env.local; POST_MERGE_CMD='test ! -e .env.local && echo no-copy-left'; run_post_merge 9 || true; cat .ticket-loop/post-merge-9.log")" || true
grep -qx secret <<<"$out" && grep -qxF 'LS .env.local .git .gitignore app.txt ' <<<"$out" && [[ "$(grep '^ST ' <<<"$out" | tr '\n' '|')" == 'ST !! .env.local|' ]] \
  || fail "POST_MERGE_COPY 파일이 정리 뒤 명령 시작 때 없거나 그 밖의 것이 남음: $out"
grep -qx no-copy-left <<<"$out" || fail "메인 체크아웃에서 지운 POST_MERGE_COPY 파일의 옛 사본이 검증 워크트리에 남음: $out"
# 한 검증 안에서는 정리하지 않는다 — 재실행 명령은 첫 실행이 남긴 산출물을 본다. 검증이 끝날 때도 정리하지 않는다 — 실패한 검증의 산출물은
# 다음 검증이 시작할 때까지 검증 워크트리에 남는다(멈춤 사유·멈춤 기록의 post_merge_worktree 가 가리키는 그대로)
out="$(pmk "POST_MERGE_CMD='echo first-run > artifact.log; exit 1'; POST_MERGE_RETRY_CMD='cat artifact.log; exit 1'; rc=0; run_post_merge 10 || rc=\$?; echo \"RC=\$rc\"; cat .ticket-loop/post-merge-10-retry.log")" || true
grep -qx 'RC=1' <<<"$out" && grep -qx first-run <<<"$out" || fail "첫 실행과 재실행 사이에 검증 워크트리를 정리함: $out"
[[ "$(cat "$K/wt/artifact.log" 2>&1)" == first-run ]] || fail "실패한 검증이 끝난 뒤 그 산출물이 검증 워크트리에 남지 않음: $(ls -A "$K/wt")"
echo "ok  검증 워크트리 정리 — POST_MERGE_COPY 는 정리 뒤에, 한 검증 안·끝에는 정리하지 않는다(#48)"
# 정리가 실패해도(권한 — 쓰기 권한을 뺀 디렉터리 안의 추적 안 된 파일) 경고 한 줄(검증 워크트리·git 의 첫 오류 줄)을 남기고 검증은 돈다.
# root 는 권한이 막지 못하므로 건너뛴다
if [[ "$(id -u)" -ne 0 ]]; then
  out="$(pmk "POST_MERGE_CMD='mkdir locked && echo x > locked/f && chmod a-w locked'; run_post_merge 11 2>/dev/null || true; POST_MERGE_CMD='echo ran'; run_post_merge 12 || true; echo \"RESULT=\$POST_MERGE_RESULT\"")" || true
  chmod u+w "$K/wt/locked" 2>/dev/null || true
  grep -qxF "#12: could not clean the check worktree ($K/wt): warning: failed to remove locked/f: Permission denied — running the check anyway" <<<"$out" \
    && grep -qE '^RESULT=passed in [0-9]+s$' <<<"$out" || fail "정리 실패에 경고 줄이 없거나 검증을 돌리지 않음: $out"
  echo "ok  검증 워크트리 정리 — 실패하면 경고 뒤 검증은 돈다(#48)"
else
  echo "skip  검증 워크트리 정리 실패(root 는 권한이 막지 못한다)"
fi
# 이미 있는 검증 워크트리 자리가 이 저장소의 연결 워크트리가 아니면 정리하지 않는다 — 경고 뒤 did not start, 검증 명령은 돌지 않는다.
# 같은 origin 을 받은 다른 클론의 워크트리와 그 클론의 메인 체크아웃(다른 git 공통 디렉터리), 이 저장소의 메인 체크아웃(공통 디렉터리는 같지만
# 연결 워크트리가 아니다 — 시작 검사를 비껴 온 경우의 두 번째 둑)
git clone -q "$K/origin.git" "$K/other" 2>/dev/null; git -C "$K/other" worktree add -q --detach "$K/other-wt" origin/main 2>/dev/null
for d in "$K/other-wt" "$K/other" "$K/repo"; do
  echo mine > "$d/untracked-note"
  out="$(pmk "POST_MERGE_WORKTREE='$d'; POST_MERGE_CMD='echo should-not-run'; rc=0; run_post_merge 13 || rc=\$?; echo \"RC=\$rc\"; echo \"RESULT=\$POST_MERGE_RESULT\"")" || true
  [[ "$(cat "$d/untracked-note" 2>&1)" == mine ]] && grep -qx 'RC=1' <<<"$out" && grep -qx 'RESULT=did not start' <<<"$out" \
    && grep -qF "#13: $d is not a linked worktree of this repository — not cleaning it" <<<"$out" && ! grep -q 'post-merge check started' <<<"$out" \
    || fail "이 저장소의 연결 워크트리가 아닌 곳($d)을 정리하거나 검증을 돌림: $out"
  rm -f "$d/untracked-note"
done
# 이 저장소의 연결 워크트리라도 브랜치에 올라 있으면 정리하지 않는다 — 루프는 검증 워크트리를 늘 브랜치 없이(detached) 만들고 옮기므로, 브랜치에
# 올라 있으면 사람의 작업 워크트리(또는 워커 워크트리)다. 경고 뒤 did not start — 추적 파일 수정·추적 안 된 파일·브랜치가 그대로다
git -C "$K/repo" worktree add -q -b human-work "$K/human-wt" origin/main 2>/dev/null
echo mine > "$K/human-wt/untracked-note"; echo edited > "$K/human-wt/app.txt"
out="$(pmk "POST_MERGE_WORKTREE='$K/human-wt'; POST_MERGE_CMD='echo should-not-run'; rc=0; run_post_merge 14 || rc=\$?; echo \"RC=\$rc\"; echo \"RESULT=\$POST_MERGE_RESULT\"")" || true
[[ "$(cat "$K/human-wt/untracked-note" 2>&1)" == mine && "$(cat "$K/human-wt/app.txt")" == edited && "$(git -C "$K/human-wt" symbolic-ref -q --short HEAD)" == human-work ]] \
  && grep -qx 'RC=1' <<<"$out" && grep -qx 'RESULT=did not start' <<<"$out" \
  && grep -qF "#14: $K/human-wt has branch human-work checked out — the loop keeps its check worktree detached" <<<"$out" && ! grep -q 'post-merge check started' <<<"$out" \
  || fail "브랜치에 올라 있는 연결 워크트리를 정리하거나 검증을 돌림: $out"
echo "ok  검증 워크트리 정리 — 이 저장소의 연결 워크트리가 아니거나 브랜치에 올라 있으면 정리하지 않고 did not start(#48)"
# 시작 검사: 병합 뒤 검증이 켜져 있고 POST_MERGE_WORKTREE 가 메인 체크아웃이면(실제 경로 비교 — 상대 경로·심볼릭 링크로 줘도) 설정 오류로 바로
# 끝낸다(POST_MERGE_EVERY 검사처럼 종료 코드 2). 메인 체크아웃의 추적 안 된 파일은 그대로다. 상대 경로는 다른 파일 경로처럼 저장소 루트 기준이다 —
# 하위 디렉터리(scripts/)에서 띄워도 "." 은 메인 체크아웃이다(그 디렉터리 기준으로 풀면 시작 검사와 정리가 다른 곳을 본다)
echo mine > "$T/untracked-note"; ln -s "$T" "$K/main-link"
for c in "$T|$T" "$T|." "$T/scripts|." "$T|$K/main-link"; do
  rc=0; err="$(cd "${c%%|*}" && POST_MERGE_CMD=true POST_MERGE_WORKTREE="${c#*|}" bash "$T/scripts/ticket-loop.sh" --dry-run 2>&1 >/dev/null)" || rc=$?
  [[ $rc -eq 2 && "$(cat "$T/untracked-note")" == mine ]] && grep -q "POST_MERGE_WORKTREE must not be the main checkout or the checkout the loop runs from (got '" <<<"$err" \
    || fail "POST_MERGE_WORKTREE=${c#*|} (${c%%|*} 에서, 메인 체크아웃) 인데 시작 검사가 종료 코드 2 로 끝내지 않음(rc=$rc): $err"
done
rm -f "$T/untracked-note"
# 자기 자리를 주거나 이번 실행에서 검증을 끄면(--skip-post-merge) 시작 검사에 걸리지 않는다(그 뒤 GitHub 조회에서 멈추는 것은 이 픽스처의 사정)
err="$(cd "$T" && POST_MERGE_CMD=true POST_MERGE_WORKTREE="$K/wt" bash scripts/ticket-loop.sh --dry-run 2>&1 >/dev/null)" || true
err+="$(cd "$T" && POST_MERGE_CMD=true POST_MERGE_WORKTREE="$T" bash scripts/ticket-loop.sh --dry-run --skip-post-merge 2>&1 >/dev/null)" || true
! grep -q 'must not be the main checkout' <<<"$err" || fail "시작 검사가 자기 자리·검증을 끈 실행을 막음: $err"
echo "ok  검증 워크트리 정리 — POST_MERGE_WORKTREE 가 메인 체크아웃이면 시작 검사가 종료 코드 2(#48)"

# 연결: 병합 뒤 창에 넣고(CI 없는 PR 은 빼고) pm_due 로 정한다. 실패 뒤처리는 post_merge_recover. 시작 때 창을 읽고, 끝날 때(대상 없음 포함)
# 스펙을 닫고(스펙을 끝냈으면 창에 적고) 남은 창을 검증한다 — 루프 끝에서 처음 닫히는 스펙(사람이 마지막 티켓을 닫음·하위 이슈 반영 지연)도
# 남은 창의 검증이 TICKET_LOOP_POST_MERGE_SPEC_COMPLETE 로 받게(#32). CI 없는 문서 PR 은 창에서 빼되, 스펙을 끝냈으면 넣는다 — 창이 비어 있어도
# (POST_MERGE_EVERY=1) 스펙 끝의 검증이 돌게. 미룰 때 계산한 대상은 메인 고리가 쓴다. 값 검사
rt="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh")"
[[ "$(grep -n 'if ! merge_pr "${pr}"; then' <<<"$rt" | cut -d: -f1)" -lt "$(grep -n 'pm_add "${n}" "${pr}"' <<<"$rt" | cut -d: -f1)" ]] \
  && grep -B2 'pm_add "${n}" "${pr}"' <<<"$rt" | grep -qF 'if [[ $ci_sec -ge 0 ]] || spec_closed_this_run "$spec"; then' \
  && grep -A1 'if pm_due "${n}" "$spec"; then' <<<"$rt" | grep -qxF '      run_post_merge "${n}" || post_rc=$?' \
  && grep -B1 'if pm_due "${n}" "$spec"; then' <<<"$rt" | head -n 1 | grep -q '^    pm_spec_closed "$spec"' \
  && [[ "$(grep -n '  close_spec_if_done "$spec"' <<<"$rt" | cut -d: -f1)" -lt "$(grep -n 'pm_spec_closed "$spec"' <<<"$rt" | cut -d: -f1)" ]] \
  && grep -qF 'POST_MERGE_RESULT="deferred ($(pm_of) pending)"' <<<"$rt" \
  && grep -qxF '    post_rc=0; post_merge_recover "${n}" || post_rc=$?' <<<"$rt" && grep -qxF '  close_spec_if_done "$spec"' <<<"$rt" \
  || fail "run_ticket 의 묶어 돌리는 검증 연결"
grep -A3 '^backend_check$' "$KIT/files/scripts/ticket-loop.sh" | sed -n 2p | grep -qx 'pm_load' \
  && grep -qF '{ close_spec_if_done "$PARENT"; pm_spec_closed "$PARENT"; pm_flush_end; write_spec_report; suggest_retro; }' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -A1 '^close_spec_if_done "$PARENT"; pm_spec_closed "$PARENT"' "$KIT/files/scripts/ticket-loop.sh" | sed -n 2p | grep -qx 'pm_flush_end' \
  && [[ "$(grep -c '^pm_flush_end$' "$KIT/files/scripts/ticket-loop.sh")" == 1 ]] \
  && grep -qF 'if [[ $NEXT_TARGETS_SET -eq 1 ]]; then targets="$NEXT_TARGETS"; NEXT_TARGETS_SET=0' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "메인의 창 읽기·끝 검증·미리 계산한 대상"
everyc() { sed -n '/^\[\[ "$POST_MERGE_EVERY" =~/p' "$KIT/files/scripts/ticket-loop.sh" | POST_MERGE_EVERY="$1" bash 2>&1; }
[[ -z "$(everyc 4)" && -z "$(everyc 12)" && -z "$(everyc 0)" && -z "$(everyc 1)" ]] && grep -q 'must be 0 or a positive integer' <<<"$(everyc -1)" \
  && grep -q "got 'x'" <<<"$(everyc x)" && grep -q "got ''" <<<"$(everyc '')" && grep -q "got '04'" <<<"$(everyc 04)" \
  || fail "POST_MERGE_EVERY 값 검사: [$(everyc 4)] [$(everyc 0)] [$(everyc -1)]"
(cd "$T" && POST_MERGE_EVERY=-1 bash scripts/ticket-loop.sh --dry-run >/dev/null 2>&1) && fail "POST_MERGE_EVERY=-1 인데 실행됨" || [[ $? -eq 2 ]] || fail "POST_MERGE_EVERY=-1 종료 코드가 2 가 아님"
grep -qxF 'POST_MERGE_EVERY="${POST_MERGE_EVERY:-4}"' "$KIT/files/scripts/ticket-loop.sh" || fail "POST_MERGE_EVERY 기본값이 4 가 아님"
echo "ok  묶어 돌리는 검증 — 연결·값 검사"
# 시작 줄의 검증 주기 — --dry-run 을 시작 줄까지 돌려 본다(가짜 gh·tmux, 후보 0건, 임시 HOME). bash 3.2(macOS 기본 /bin/bash)는 $( ) 안 case 의
# 괄호 없는 패턴에서 구문 오류를 내고 case 원문을 찍었다(#65) — bash -n 은 통과하므로 /bin/bash 가 3.x 면 그 bash 로도 돌린다
DS="$T/dry-start"; mkdir -p "$DS/bin" "$DS/home"
cat > "$DS/bin/gh" <<'GH'
#!/bin/bash
case "$1 $2" in
  "repo view") case "$*" in *nameWithOwner*) echo o/r ;; *defaultBranchRef*) echo main ;; *) echo https://example.test/o/r ;; esac ;;
  "issue list") echo '[]' ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
GH
printf '#!/bin/bash\nexit 0\n' > "$DS/bin/tmux"; chmod +x "$DS/bin/gh" "$DS/bin/tmux"
shells=(bash)
if [[ "$(/bin/bash -c 'echo "${BASH_VERSINFO[0]}"' 2>/dev/null)" == 3 ]]; then shells+=(/bin/bash); else echo "skip  시작 줄의 검증 주기 — /bin/bash 가 3.x 가 아니라 bash 3.2 실행 검사는 건너뜀"; fi
for shell in "${shells[@]}"; do
  for c in '1|post-merge check: on — c' '0|post-merge check: on, when a spec or the run ends — c' '4|post-merge check: on, every 4 merged tickets and when a spec or the run ends — c'; do
    rc=0; out="$(cd "$T" && HOME="$DS/home" PATH="$DS/bin:$PATH" BACKEND=tmux AGENT=codex POST_MERGE_CMD=c POST_MERGE_RETRY_CMD= POST_MERGE_EVERY="${c%%|*}" "$shell" scripts/ticket-loop.sh --dry-run 2>&1)" || rc=$?
    [[ $rc -eq 0 ]] && ! grep -q 'syntax error' <<<"$out" && sed 's/^\[[^]]*\] //' <<<"$out" | grep -qxF "${c#*|}" \
      || fail "시작 줄의 검증 주기($shell, POST_MERGE_EVERY=${c%%|*}, rc=$rc): $out"
  done
  # 같은 트리면 건너뛰는 설정(#73)은 켜졌을 때만 시작 줄에 붙는다(꺼졌으면 위 기대값 그대로)
  rc=0; out="$(cd "$T" && HOME="$DS/home" PATH="$DS/bin:$PATH" BACKEND=tmux AGENT=codex POST_MERGE_CMD=c POST_MERGE_RETRY_CMD= POST_MERGE_EVERY=1 POST_MERGE_SKIP_SAME_TREE=1 "$shell" scripts/ticket-loop.sh --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 0 ]] && sed 's/^\[[^]]*\] //' <<<"$out" | grep -qxF 'post-merge check: on — c; skipped when the tree is the one CI passed on, except at a spec end (POST_MERGE_SKIP_SAME_TREE=1)' \
    || fail "시작 줄의 같은 트리 건너뛰기 설정($shell, rc=$rc): $out"
done
out="$(cd "$T" && HOME="$DS/home" PATH="$DS/bin:$PATH" BACKEND=tmux AGENT=codex POST_MERGE_CMD=c bash scripts/ticket-loop.sh --dry-run --skip-post-merge 2>&1)" || fail "--skip-post-merge --dry-run 실패: $out"
sed 's/^\[[^]]*\] //' <<<"$out" | grep -qxF 'post-merge check: off' || fail "검증을 끈 실행의 시작 줄: $out"
echo "ok  시작 줄의 검증 주기 — --dry-run(${shells[*]})"
# 시작 줄의 커넥터(#86) — claude 워커면 한 줄. Orca 는 첫 기동을 Orca 가 하므로 끄지 못한다고 알린다. claude 가 아니면 줄이 없다
cat > "$DS/bin/orca" <<'ORCA'
#!/bin/bash
case "$1 $2" in "repo list") echo '{"result":{"repos":[{"id":"r1","gitRemoteIdentity":{"canonicalKey":"github.com/o/r"}}]}}' ;; esac
ORCA
cp "$DS/bin/tmux" "$DS/bin/cmux"; chmod +x "$DS/bin/orca"
start_line() {  # $1 찾을 줄머리(ERE), $2 셸, 나머지는 환경변수 → --dry-run 시작 줄 가운데 그 줄(없으면 빈 값)
  local re="$1" shell="$2" rc=0 out; shift 2
  out="$(cd "$T" && env -u AGENT_CONNECTORS -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_EFFORT_LEVEL HOME="$DS/home" PATH="$DS/bin:$PATH" ORCA_CLI=orca CMUX_CLI=cmux "$@" "$shell" scripts/ticket-loop.sh --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 0 ]] && grep -q 'No tickets to process\.' <<<"$out" || { echo "dry-run 실패(rc=$rc): $out"; return 0; }
  sed 's/^\[[^]]*\] //' <<<"$out" | grep -E "^(${re})" || true
}
connector_line() { start_line connectors: "$@"; }
off='connectors: off (ENABLE_CLAUDEAI_MCP_SERVERS=false on the agent command)'; on='connectors: left on (AGENT_CONNECTORS=1)'
for shell in "${shells[@]}"; do
  for be in tmux cmux; do
    out="$(connector_line "$shell" BACKEND="$be" AGENT=claude)"; [[ "$out" == "$off" ]] || fail "#86: $be 의 커넥터 시작 줄($shell): $out"
  done
  out="$(connector_line "$shell" BACKEND=orca AGENT=claude)"; [[ "$out" == 'connectors: left on at first launch — Orca starts the agent itself' ]] || fail "#86: Orca 의 커넥터 시작 줄($shell): $out"
  for be in tmux cmux orca; do
    out="$(connector_line "$shell" BACKEND="$be" AGENT=claude AGENT_CONNECTORS=1)"; [[ "$out" == "$on" ]] || fail "#86: $be AGENT_CONNECTORS=1 의 시작 줄($shell): $out"
  done
  out="$(connector_line "$shell" BACKEND=tmux AGENT=codex)"; [[ -z "$out" ]] || fail "#86: codex 인데 커넥터 시작 줄이 있음($shell): $out"
done
# 저장소 loop.env 에 적은 값이 듣고, 실행할 때 준 환경변수가 그것을 이긴다
printf '%s\n' 'AGENT_CONNECTORS="${AGENT_CONNECTORS:-1}"' > "$T/.ticket-loop/loop.env"
out="$(connector_line bash BACKEND=tmux AGENT=claude)"; [[ "$out" == "$on" ]] || fail "#86: loop.env 의 AGENT_CONNECTORS 를 읽지 않음: $out"
out="$(connector_line bash BACKEND=tmux AGENT=claude AGENT_CONNECTORS=0)"; [[ "$out" == "$off" ]] || fail "#86: 환경변수가 loop.env 의 AGENT_CONNECTORS 를 이기지 않음: $out"
rm -f "$T/.ticket-loop/loop.env"
echo "ok  시작 줄의 커넥터 — --dry-run(#86, ${shells[*]})"
# 시작 줄의 effort(#85) — 준 것만 찍는다. CLAUDE_CODE_EFFORT_LEVEL 은 --effort 와 Agent 도구의 effort 를 모두 이기므로(실측), effort 를 줬는데 그 변수가 있으면 알린다
we='worker effort: medium (--effort on the agent command)'; re='review effort: high (asked in the worker prompt)'
for shell in "${shells[@]}"; do
  eline() { start_line 'worker effort|review effort|note: CLAUDE_CODE' "$shell" "$@"; }
  out="$(eline BACKEND=tmux AGENT=claude)"; [[ -z "$out" ]] || fail "#85: 주지 않은 effort 의 시작 줄이 있음($shell): $out"
  out="$(eline BACKEND=tmux AGENT=claude CLAUDE_CODE_EFFORT_LEVEL=low)"; [[ -z "$out" ]] || fail "#85: effort 를 안 줬는데 CLAUDE_CODE_EFFORT_LEVEL 을 알림($shell): $out"
  out="$(eline BACKEND=cmux AGENT=claude AGENT_EFFORT=medium REVIEW_EFFORT=high)"; [[ "$out" == "$we"$'\n'"$re" ]] || fail "#85: effort 시작 줄($shell): $out"
  out="$(eline BACKEND=orca AGENT=claude REVIEW_EFFORT=high)"; [[ "$out" == "$re" ]] || fail "#85: Orca 의 리뷰 effort 시작 줄($shell): $out"
  for v in AGENT_EFFORT=medium REVIEW_EFFORT=high; do
    out="$(eline BACKEND=tmux AGENT=claude "$v" CLAUDE_CODE_EFFORT_LEVEL=low)"; [[ "$(wc -l <<<"$out")" -eq 2 && "$out" == *"note: CLAUDE_CODE_EFFORT_LEVEL=low is set here"* ]] || fail "#85: $v 와 함께 있는 CLAUDE_CODE_EFFORT_LEVEL 을 알리지 않음($shell): $out"
  done
  out="$(eline BACKEND=tmux AGENT=codex AGENT_EFFORT=medium AGENT_EFFORT_FLAG=--think CLAUDE_CODE_EFFORT_LEVEL=low)"; [[ "$out" == 'worker effort: medium (--think on the agent command)' ]] || fail "#85: codex 의 effort 시작 줄($shell): $out"
done
echo "ok  시작 줄의 effort — --dry-run(#85, ${shells[*]})"
# #72: 시작할 때 비어 있어야 하는 포트(LOOP_PORTS, 검증이 켜졌으면 POST_MERGE_PORT)가 차 있으면 첫 워커 전에 종료 코드 2로 거부한다 — 스크립트째로
# 돌린다(가짜 gh·tmux·lsof·osascript·curl, 진짜 git). 거부는 멈춤 기록·알림·Slack 을 남기지 않고, --dry-run·--allow-port-in-use 는 note 한 줄로 진행한다.
# 대상이 없으면 거부하지 않는다. LOOP_PORTS 값이 포트가 아니면 시작 전에 거부한다. /bin/bash 가 3.x 면 그 bash 로도 돌린다
PI="$(cd "$T" && pwd -P)/port-in-use"; mkdir -p "$PI/bin" "$PI/home"
cat > "$PI/bin/gh" <<'GH'
#!/bin/bash
case "$1 $2" in
  "repo view") case "$*" in *nameWithOwner*) echo o/r ;; *defaultBranchRef*) echo main ;; *) echo https://example.test/o/r ;; esac ;;
  "issue list") if [[ -n "${FAKE_TICKET:-}" ]]; then echo '[{"number": 12, "title": "T12", "labels": [], "assignees": []}]'; else echo '[]'; fi ;;
  "api repos/o/r/issues/12"|"api repos/o/r/issues/12/dependencies/blocked_by") echo 0 ;;
  "pr list") echo '[]' ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
GH
# 가짜 lsof -nP -iTCP:<포트> -sTCP:LISTEN: FAKE_LISTEN("포트:명령:pid" 공백 구분)에 있는 포트만 LISTEN 중이다
cat > "$PI/bin/lsof" <<'SH'
#!/bin/bash
port=""; for a in "$@"; do case "$a" in -iTCP:*) port="${a#-iTCP:}" ;; esac; done
for l in ${FAKE_LISTEN:-}; do
  [[ "${l%%:*}" == "$port" ]] || continue
  IFS=: read -r _ cmd pid <<<"$l"
  echo "COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME"; echo "$cmd $pid t 20u IPv6 0x1 0t0 TCP *:$port (LISTEN)"; exit 0
done
exit 1
SH
printf '#!/bin/bash\nexit 0\n' > "$PI/bin/tmux"
printf '#!/bin/bash\necho osascript >> "$PI/calls"\n' > "$PI/bin/osascript"
printf '#!/bin/bash\necho curl >> "$PI/calls"\n' > "$PI/bin/curl"
chmod +x "$PI/bin/"*
rm -rf "$PI/repo"; git -C "$PI" init -q -b main repo; git -C "$PI/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$PI/repo/scripts" "$PI/repo/.ticket-loop"; cp "$KIT/files/scripts/ticket-loop.sh" "$PI/repo/scripts/"
pi_run() {   # $1 셸, 나머지: 환경(VAR=값)… -- 루프 인자 → out(stderr 포함)·PI_RC(종료 코드)
  local shell="$1" envs=(); shift
  while [[ $# -gt 0 && "$1" != -- ]]; do envs+=("$1"); shift; done; shift
  rm -rf "$PI/repo/.ticket-loop/stops" "$PI/calls" "$PI/home/.cache"; mkdir -p "$PI/repo/.ticket-loop/stops"
  PI_RC=0
  out="$(cd "$PI/repo" && env HOME="$PI/home" XDG_CONFIG_HOME="$PI/home/.config" PATH="$PI/bin:$PATH" PI="$PI" BACKEND=tmux AGENT=codex LOG_FILE=/dev/null \
    POST_MERGE_CMD=c POST_MERGE_RETRY_CMD= POST_MERGE_PORT=3000 LOOP_PORTS= SLACK_WEBHOOK_URL=https://hooks.example.test/x LOOP_TRIAGE=0 REPORT_OPEN=0 \
    ${envs[@]+"${envs[@]}"} "$shell" scripts/ticket-loop.sh "$@" 2>&1)" || PI_RC=$?
}
pi_stops() { ls "$PI/repo/.ticket-loop/stops/" 2>/dev/null | wc -l | tr -d ' '; }
pi_calls() { cat "$PI/calls" 2>/dev/null | paste -sd , - || true; }
for shell in "${shells[@]}"; do
  # 검증 포트가 차 있고 처리할 티켓이 있음 → 거부(2), 포트·점유 프로세스·우회 플래그, 멈춤 기록·알림 없음, 워커 없음
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=3000:node:75861 --
  [[ $PI_RC -eq 2 ]] && grep -qF 'port 3000 in use (node pid 75861)' <<<"$out" && grep -qF -- '--allow-port-in-use' <<<"$out" \
    && ! grep -q '=== #12' <<<"$out" && ! grep -q 'unexpected exit\|ERROR' <<<"$out" && [[ "$(pi_stops)" == 0 && -z "$(pi_calls)" ]] \
    || fail "#72 차 있는 검증 포트에 거부하지 않음($shell, rc=$PI_RC, stops $(pi_stops), calls $(pi_calls)): $out"
  [[ ! -d "$PI/repo/.git/ticket-loop.lock" ]] || fail "#72 거부한 실행이 잠금을 남김($shell)"
  # --dry-run 은 거부하지 않고(0) 실제 실행은 거부한다고 알린다
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=3000:node:75861 -- --dry-run
  [[ $PI_RC -eq 0 ]] && grep -qF 'note: port 3000 in use (node pid 75861)' <<<"$out" && grep -qF 'A real run refuses to start' <<<"$out" && grep -qF -- '--allow-port-in-use' <<<"$out" \
    || fail "#72 --dry-run($shell, rc=$PI_RC): $out"
  # --dry-run --allow-port-in-use 는 거부한다고 말하지 않는다. 대상 없는 --dry-run 은 포트를 보지 않는다
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=3000:node:75861 -- --dry-run --allow-port-in-use
  [[ $PI_RC -eq 0 ]] && grep -qF 'going ahead (--allow-port-in-use)' <<<"$out" && ! grep -q 'refuses' <<<"$out" || fail "#72 --dry-run --allow-port-in-use($shell, rc=$PI_RC): $out"
  pi_run "$shell" FAKE_LISTEN=3000:node:75861 -- --dry-run
  [[ $PI_RC -eq 0 ]] && grep -q 'No tickets to process\.' <<<"$out" && ! grep -q 'in use' <<<"$out" || fail "#72 대상 없는 --dry-run 이 포트 줄을 찍음($shell, rc=$PI_RC): $out"
  # --allow-port-in-use 는 note 한 줄 뒤 진행한다(시작 알림, 첫 티켓) — 이 가짜 저장소엔 origin 이 없어 그 뒤에 멈춘다
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=3000:node:75861 -- --allow-port-in-use
  [[ $PI_RC -ne 2 ]] && [[ "$(grep -c 'port 3000 in use' <<<"$out")" -eq 1 ]] && grep -qF "note: port 3000 in use (node pid 75861) — going ahead (--allow-port-in-use). The worker's checks before its PR and the post-merge check (up to 10m) may wait for it" <<<"$out" \
    && grep -q '=== #12 T12 ===' <<<"$out" && [[ "$(pi_calls)" == curl* ]] && ! grep -q 'refusing to start' <<<"$out" \
    || fail "#72 --allow-port-in-use 가 진행하지 않음($shell, rc=$PI_RC, calls $(pi_calls)): $out"
  # 대상이 없으면 거부하지 않는다
  pi_run "$shell" FAKE_LISTEN=3000:node:75861 --
  [[ $PI_RC -eq 0 ]] && grep -q 'No tickets to process\.' <<<"$out" && ! grep -q 'refusing to start' <<<"$out" || fail "#72 대상 없는 실행이 거부됨($shell, rc=$PI_RC): $out"
  # LOOP_PORTS 는 --skip-post-merge 여도 본다. 비어 있으면 --skip-post-merge 는 POST_MERGE_PORT 를 보지 않는다(지금과 같다)
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=4000:python:4242 LOOP_PORTS=4000 -- --skip-post-merge
  [[ $PI_RC -eq 2 ]] && grep -qF 'port 4000 in use (python pid 4242)' <<<"$out" || fail "#72 LOOP_PORTS 를 --skip-post-merge 에서 보지 않음($shell, rc=$PI_RC): $out"
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=3000:node:75861 -- --skip-post-merge
  [[ $PI_RC -ne 2 ]] && ! grep -q 'port 3000 in use' <<<"$out" && grep -q '=== #12 T12 ===' <<<"$out" || fail "#72 LOOP_PORTS 없이 --skip-post-merge 가 POST_MERGE_PORT 로 거부함($shell, rc=$PI_RC): $out"
  # 같은 포트는 한 번만(LOOP_PORTS 와 POST_MERGE_PORT 사이, LOOP_PORTS 안), 둘 다 차 있으면 둘 다
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=3000:node:75861 LOOP_PORTS=3000 --
  [[ $PI_RC -eq 2 && "$(grep -c 'port 3000 in use' <<<"$out")" -eq 1 ]] && grep -qF 'PR and the post-merge check wait for it' <<<"$out" || fail "#72 LOOP_PORTS·POST_MERGE_PORT 의 같은 포트가 두 번 나옴($shell, rc=$PI_RC): $out"
  pi_run "$shell" FAKE_TICKET=1 FAKE_LISTEN=4000:python:4242 'LOOP_PORTS=4000 4000' --
  [[ $PI_RC -eq 2 && "$(grep -c 'port 4000 in use' <<<"$out")" -eq 1 ]] && grep -qF 'refusing to start: stop that process' <<<"$out" || fail "#72 LOOP_PORTS 안의 같은 포트가 두 번 나옴($shell, rc=$PI_RC): $out"
  pi_run "$shell" FAKE_TICKET=1 'FAKE_LISTEN=3000:node:75861 4000:python:4242' LOOP_PORTS=4000 --
  [[ $PI_RC -eq 2 ]] && grep -qF 'port 4000 in use (python pid 4242)' <<<"$out" && grep -qF 'port 3000 in use (node pid 75861)' <<<"$out" && grep -qF 'stop those processes' <<<"$out" || fail "#72 차 있는 두 포트가 다 나오지 않음($shell, rc=$PI_RC): $out"
  # 포트가 모두 비어 있으면 포트 줄이 없다
  pi_run "$shell" FAKE_TICKET=1 LOOP_PORTS=4000 --
  [[ $PI_RC -ne 2 ]] && ! grep -q 'in use' <<<"$out" && grep -q '=== #12 T12 ===' <<<"$out" || fail "#72 빈 포트에 포트 줄이 나옴($shell, rc=$PI_RC): $out"
  # LOOP_PORTS 값 검사 — 시작 전에 2
  for bad in abc 70000 0 '3000 x'; do
    pi_run "$shell" FAKE_TICKET=1 "LOOP_PORTS=$bad" --
    [[ $PI_RC -eq 2 ]] && grep -qF "LOOP_PORTS must be" <<<"$out" && ! grep -q 'ticket-loop-kit' <<<"$out" || fail "#72 LOOP_PORTS='$bad' 를 거부하지 않음($shell, rc=$PI_RC): $out"
  done
done
echo "ok  시작 때 포트 점유 → 거부·--dry-run·--allow-port-in-use·LOOP_PORTS(#72, ${shells[*]})"
# #67 을 스크립트째로: 멈춤 기록의 티켓이 루프 밖에서 병합된 저장소에서 대상 0건으로 돌린다(가짜 gh·tmux, 진짜 git). --dry-run 은 찍기만 하고,
# 실제 실행은 워크트리·브랜치를 지우고 그 병합의 검증 로그(post-merge-153-end.log)를 남기고 기록에 해결을 표시한다. bash 3.2 로도 돌린다
OM="$(cd "$T" && pwd -P)/outside-merge"; mkdir -p "$OM/bin" "$OM/home"
cat > "$OM/bin/gh" <<'GH'
#!/bin/bash
case "$1 $2" in
  "repo view") case "$*" in *nameWithOwner*) echo o/r ;; *defaultBranchRef*) echo main ;; *) echo https://example.test/o/r ;; esac ;;
  "issue list") echo '[]' ;;
  "issue view") case "$*" in *title*) echo "T$3" ;; *) echo CLOSED ;; esac ;;
  "pr list") cat "$OM/prs.json" ;;
  "issue edit") echo "edit $3 $5" >> "$OM/edits" ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
GH
printf '#!/bin/bash\nexit 0\n' > "$OM/bin/tmux"; printf '#!/bin/bash\nexit 0\n' > "$OM/bin/osascript"; chmod +x "$OM/bin/"*
om_run() { (cd "$OM/repo" && HOME="$OM/home" XDG_CONFIG_HOME="$OM/home/.config" PATH="$OM/bin:$PATH" OM="$OM" BACKEND=tmux AGENT=codex WORKTREE_DIR="$OM/wts" \
  POST_MERGE_CMD='echo checked-at "$(git rev-parse HEAD)"' POST_MERGE_RETRY_CMD= SLACK_WEBHOOK_URL= LOOP_TRIAGE=0 REPORT_OPEN=0 "$@" 2>&1); }
for shell in "${shells[@]}"; do
  rm -rf "$OM/repo" "$OM/origin.git" "$OM/wts" "$OM/home/.cache" "$OM/edits"
  git -C "$OM" init -q --bare origin.git; git clone -q "$OM/origin.git" "$OM/repo" 2>/dev/null
  git -C "$OM/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$OM/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'merge #153'; OMC="$(git -C "$OM/repo" rev-parse HEAD)"
  git -C "$OM/repo" push -q origin HEAD:main 2>/dev/null; git -C "$OM/repo" fetch -q origin
  mkdir -p "$OM/repo/scripts" "$OM/repo/.ticket-loop/stops"; cp "$KIT/files/scripts/ticket-loop.sh" "$OM/repo/scripts/"
  git -C "$OM/repo" worktree add -q -b issue-153 "$OM/wts/issue-153" origin/main; git -C "$OM/wts/issue-153" checkout -q -b issue-153-bot
  git -C "$OM/wts/issue-153" push -q origin issue-153-bot 2>/dev/null
  jq -n --arg wt "$OM/wts/issue-153" '{id: "20261121-080705-153", kind: "usage_limit", mode: "manual", created_at: "2026-11-20T23:07:05Z", repo: "o/r", issue: 153, spec: 141, pr: null,
    worker_worktree: $wt, backend: "tmux", rerun: "bash scripts/ticket-loop.sh --parent 141"}' > "$OM/repo/.ticket-loop/stops/20261121-080705-153.json"
  jq -n --arg c "$OMC" '[{number: 167, headRefName: "issue-153-bot", mergeCommit: {oid: $c}, mergedAt: "2026-11-21T01:00:00Z"}]' > "$OM/prs.json"
  rc=0; out="$(om_run "$shell" scripts/ticket-loop.sh --dry-run)" || rc=$?
  [[ $rc -eq 0 ]] && grep -qF "#153: PR #167 was merged outside the loop after the stop — a real run cleans up the worktree $OM/wts/issue-153, local branch issue-153-bot, local branch issue-153, origin/issue-153-bot and queues the merge for the post-merge check" <<<"$out" \
    && [[ -d "$OM/wts/issue-153" && ! -e "$OM/edits" && "$(jq -r .resolved_at "$OM/repo/.ticket-loop/stops/20261121-080705-153.json")" == null && ! -e "$OM/repo/.git/ticket-loop-post-merge.json" ]] \
    || fail "#67 스크립트째 --dry-run($shell, rc=$rc): $out"
  rc=0; out="$(om_run "$shell" scripts/ticket-loop.sh)" || rc=$?
  pmlog="$(ls "$OM/repo/.ticket-loop/"post-merge-153*.log 2>/dev/null | head -n 1)"
  [[ $rc -eq 0 ]] && ! grep -q 'syntax error\|unbound variable\|ERROR' <<<"$out" \
    && grep -qF "#153: PR #167 was merged outside the loop after the stop — cleaned up the worktree $OM/wts/issue-153, local branch issue-153-bot, local branch issue-153, origin/issue-153-bot; queued for the post-merge check" <<<"$out" \
    && grep -q 'post-merge check: 1 merged ticket from an earlier run not checked yet (#153)' <<<"$out" && grep -q 'No tickets to process\.' <<<"$out" \
    && grep -q 'post-merge check at the end of the run: passed' <<<"$out" \
    || fail "#67 스크립트째 실행($shell, rc=$rc): $out"
  [[ -n "$pmlog" ]] && grep -qF "checked-at $OMC" "$pmlog" || fail "#67: 루프 밖 병합의 검증 로그가 없거나 그 커밋에서 돌지 않음($shell): $pmlog $(cat "$pmlog" 2>/dev/null)"
  [[ ! -e "$OM/wts/issue-153" && -z "$(git -C "$OM/repo" branch --list issue-153 issue-153-bot)" && -z "$(git -C "$OM/repo" ls-remote --heads origin issue-153-bot)" ]] || fail "#67: 스크립트째 실행 뒤 워크트리·브랜치가 남음($shell)"
  [[ "$(jq -r '[.resolution, .resolved_pr] | join("|")' "$OM/repo/.ticket-loop/stops/20261121-080705-153.json")" == "merged-outside-loop|167" \
     && "$(sort "$OM/edits" | paste -sd , -)" == "edit 153 in-review,edit 153 loop-stopped" && "$(jq -c '.pending' "$OM/repo/.git/ticket-loop-post-merge.json")" == "[]" ]] \
    || fail "#67: 스크립트째 실행 뒤 기록·라벨·창($shell): $(cat "$OM/repo/.ticket-loop/stops/20261121-080705-153.json") / $(cat "$OM/edits" 2>/dev/null) / $(cat "$OM/repo/.git/ticket-loop-post-merge.json" 2>/dev/null)"
  # 다시 돌리면 그 기록을 다시 처리하지 않는다
  out="$(om_run "$shell" scripts/ticket-loop.sh)" || fail "#67: 두 번째 실행 실패($shell): $out"
  ! grep -q 'merged outside the loop' <<<"$out" || fail "#67: 해결된 기록을 두 번째 실행이 다시 처리함($shell): $out"
done
echo "ok  루프 밖 병합 — 스크립트째 --dry-run·정리·검증 로그·해결 표시(#67, ${shells[*]})"
grep -q 'LOG_START_BYTES=$(( $(wc -c < "$LOG_FILE") ))' "$KIT/files/scripts/ticket-loop.sh" || fail "시작 때 로그 파일 크기(LOG_START_BYTES)를 기억하지 않음"
grep -q '^LOG_FILE="$(abs_path "$LOG_FILE")"$' "$KIT/files/scripts/ticket-loop.sh" && grep -q '^RECORDS_FILE="$(abs_path "$RECORDS_FILE")"$' "$KIT/files/scripts/ticket-loop.sh" && grep -q '^REPORT_DIR="$(abs_path "$REPORT_DIR")"$' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -qxF '[[ -z "$POST_MERGE_WORKTREE" ]] || POST_MERGE_WORKTREE="$(abs_path "$POST_MERGE_WORKTREE")"' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "LOG_FILE·RECORDS_FILE·REPORT_DIR·POST_MERGE_WORKTREE 를 시작 때 절대 경로로 굳히지 않는다"
[[ "$(cd "$P/repo" && ROOT="$P/repo" FN="$P/fn.sh" bash -c 'source "$FN"; abs_path /dev/null; echo; abs_path /abs/x; echo; abs_path rel/y')" == $'/dev/null\n/abs/x\n'"$P/repo/rel/y" ]] || fail "abs_path 가 /dev/null·절대 경로를 그대로 두고 상대 경로만 ROOT 에 붙이지 않는다"

# 진행 로그: 실제 git 저장소에서 progress_reset/check 를 그대로 부른다 — 브랜치·첫 수정·커밋은 바로 한 줄, 심장박동은 변경 파일 목록이
# 지난 줄과 다를 때만(같으면 HEARTBEAT_SEC=0 이어도 조용하다). 원격 추적 ref(origin/main)가 없는 저장소라 BASE_BRANCH 를 줘도 줄은 전과 같다
Q="$T/progress"; mkdir -p "$Q"; git -C "$Q" init -q -b main repo; git -C "$Q/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
sed -n '/^# ----- 진행 로그 -----/,/^# ----- 진행 로그 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh" > "$Q/fn.sh"
grep -q '^progress_check() ' "$Q/fn.sh" && grep -q '^idle_wait_ms() ' "$Q/fn.sh" || fail "진행 로그 함수(progress_check·idle_wait_ms)를 찾지 못함"
out="$(cd "$Q" && FN="$Q/fn.sh" bash -c '
  set -euo pipefail
  log() { echo "[$1] ${*:2}"; }; c() { git -C repo -c user.name=t -c user.email=t@t "$@"; }
  PROGRESS_SEC=60; IDLE_WAIT_MS=600000; HEARTBEAT_SEC=300; BASE_BRANCH=main
  source "$FN"
  progress_reset "$PWD/repo"
  echo "== quiet"; progress_check 7
  echo "== quiet-heartbeat0"; HEARTBEAT_SEC=0 progress_check 7
  echo "== branch+edit"; c checkout -q -b issue-7-export; printf a > repo/a.ts; printf b > repo/b.ts; printf c > repo/c.ts; printf d > repo/d.ts; progress_check 7
  echo "== same"; progress_check 7
  echo "== commits"; c add a.ts; c commit -q -m "feat: a #7"; c add b.ts; c commit -q -m "test: b #7"; progress_check 7
  echo "== amend"; c commit -q --amend -m "test: b amended #7"; progress_check 7
  echo "== heartbeat-after-commit"; HEARTBEAT_SEC=0 progress_check 7
  echo "== heartbeat-changed"; printf e > repo/e.ts; HEARTBEAT_SEC=0 progress_check 7
  echo "== sync"; progress_sync; HEARTBEAT_SEC=0 progress_check 7
  echo "== wait $(idle_wait_ms) $(PROGRESS_SEC=0 idle_wait_ms)"
  echo "== gone"; PROG_WT=/nonexistent progress_check 7' 2>&1)" || fail "진행 로그 함수 실패: $out"
want="== quiet
== quiet-heartbeat0
== branch+edit
[step] #7: branch issue-7-export
[step] #7: first file changes — a.ts, b.ts, c.ts +1 more
== same
== commits
[step] #7: commit SHA feat: a #7
[step] #7: commit SHA test: b #7
== amend
[step] #7: commit SHA test: b amended #7
== heartbeat-after-commit
== heartbeat-changed
[#7: working — 0m elapsed, 3 uncommitted files: c.ts, d.ts, e.ts] 
== sync
== wait 60000 600000
== gone"
[[ "$(sed -E 's/commit [0-9a-f]{7,} /commit SHA /' <<<"$out")" == "$want" ]] || fail "진행 로그 출력이 기대와 다르다:
$out"
grep -q 'progress_reset "${wt_path}"' "$KIT/files/scripts/ticket-loop.sh" && grep -q '^  progress_sync$' "$KIT/files/scripts/ticket-loop.sh" || fail "run_ticket 이 progress_reset(PR 대기 전)·progress_sync(PR 열린 뒤)를 부모 셸에서 부르지 않는다"
[[ "$(grep -c 'progress_check "${n}"\|progress_check "${CUR_N}"' "$KIT/files/scripts/ticket-loop.sh")" -ge 3 ]] || fail "wait_for_pr·repair 가 progress_check 를 부르지 않는다"
echo "ok  진행 로그(브랜치·첫 수정·커밋·심장박동은 목록이 달라질 때만)"

# 진행 로그 — 기본 브랜치 커밋은 워커 커밋이 아니다(#6): 워크트리를 base A 에서 만든 뒤 origin/main 이 B·C 로 앞서고, 워커가
# `git fetch && git checkout -b issue-8-x origin/main` 으로 C 에서 브랜치를 따면 B·C 의 commit 줄 대신 "base moved to C" 한 줄.
# 이어서 워커가 D 를 만들면 commit D 한 줄만(A..D 범위의 B·C 는 origin/main 에서 닿으므로 뺀다). amend 는 전처럼 새 HEAD 한 줄
B="$T/progress-base"; mkdir -p "$B"; git -C "$B" init -q --bare origin.git
git -C "$B" init -q -b main repo; git -C "$B/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "init A"
git -C "$B/repo" remote add origin "$B/origin.git"; git -C "$B/repo" push -q -u origin main 2>/dev/null
git -C "$B" clone -q origin.git other 2>/dev/null
git -C "$B/other" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "feat: b (merged by someone else)"
git -C "$B/other" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "feat: c (merged by someone else)"
git -C "$B/other" push -q origin main 2>/dev/null
out="$(cd "$B" && FN="$Q/fn.sh" bash -c '
  set -euo pipefail
  log() { echo "[$1] ${*:2}"; }; c() { git -C repo -c user.name=t -c user.email=t@t "$@"; }
  PROGRESS_SEC=60; IDLE_WAIT_MS=600000; HEARTBEAT_SEC=300; BASE_BRANCH=main
  source "$FN"
  progress_reset "$PWD/repo"
  echo "== quiet"; progress_check 8
  echo "== fetch+branch-at-C"; c fetch -q origin; c checkout -q -b issue-8-x origin/main; progress_check 8
  echo "== same"; progress_check 8
  echo "== commit-D"; printf d > repo/d.ts; c add d.ts; c commit -q -m "feat: d #8"; progress_check 8
  echo "== amend"; c commit -q --amend -m "feat: d amended #8"; progress_check 8
  echo "== base-sha $(c rev-parse --short origin/main)"' 2>&1)" || fail "진행 로그(기본 브랜치 이동) 함수 실패: $out"
csha="$(git -C "$B/other" rev-parse --short main)"
want="== quiet
== fetch+branch-at-C
[step] #8: branch issue-8-x
[step] #8: base moved to ${csha}
== same
== commit-D
[step] #8: commit SHA feat: d #8
== amend
[step] #8: commit SHA feat: d amended #8
== base-sha ${csha}"
[[ "$(sed -E 's/commit [0-9a-f]{7,} /commit SHA /' <<<"$out")" == "$want" ]] || fail "진행 로그(기본 브랜치 이동) 출력이 기대와 다르다:
$out"
grep -q 'merged by someone else' <<<"$out" && fail "기본 브랜치의 커밋이 워커 커밋처럼 찍혔다:
$out"
grep -q -- '--not "$base"' "$KIT/files/scripts/ticket-loop.sh" && grep -q 'refs/remotes/origin/${BASE_BRANCH}' "$KIT/files/scripts/ticket-loop.sh" || fail "progress_check 가 origin/<BASE_BRANCH> 에서 닿는 커밋을 빼지 않는다"
echo "ok  진행 로그 — 기본 브랜치에서 딴 커밋은 base moved 한 줄, 워커 커밋만 commit 줄"

# 티켓의 PR 찾기: head 브랜치가 issue-N 과 같거나 issue-N- 로 시작하는 것만. issue-1020·issue-1020-x 는 #102 가 아니다
# (rental-portal #102 실측 — 워커가 워크트리 브랜치 issue-102 에 그대로 커밋해 PR 을 열었고 접두 `N-`만 보던 루프가 못 찾았다)
P="$T/prfind"; mkdir -p "$P"
sed -n '/^open_pr_for() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$P/fn.sh"
grep -q '^open_pr_for() ' "$P/fn.sh" || fail "open_pr_for 를 찾지 못함"
printf '#!/usr/bin/env bash\ncat "$PRS"\n' > "$P/gh"; chmod +x "$P/gh"
prfind() { (cd "$P" && PATH="$P:$PATH" PRS="$P/prs.json" BRANCH_PREFIX=issue- bash -c 'set -euo pipefail; source fn.sh; open_pr_for 102'); }
echo '[{"number":130,"headRefName":"issue-1020"},{"number":131,"headRefName":"issue-1020-x"},{"number":120,"headRefName":"issue-102"}]' > "$P/prs.json"
[[ "$(prfind)" == "120" ]] || fail "open_pr_for: head 가 issue-102 인 PR 을 못 찾음(또는 issue-1020 을 잡음): $(prfind)"
echo '[{"number":130,"headRefName":"issue-1020"},{"number":121,"headRefName":"issue-102-dispatch-cutoff"}]' > "$P/prs.json"
[[ "$(prfind)" == "121" ]] || fail "open_pr_for: head 가 issue-102-slug 인 PR 을 못 찾음: $(prfind)"
echo '[{"number":130,"headRefName":"issue-1020"},{"number":131,"headRefName":"issue-1020-x"},{"number":132,"headRefName":"issue-10"}]' > "$P/prs.json"
[[ -z "$(prfind)" ]] || fail "open_pr_for: issue-1020·issue-1020-x·issue-10 을 #102 로 잡음: $(prfind)"
echo '[]' > "$P/prs.json"
[[ -z "$(prfind)" ]] || fail "open_pr_for: PR 이 없는데 값이 나옴"
# ticket-state.sh 의 PR 필터도 같은 규칙, 원격 브랜치 조회는 issue-N 과 issue-N-* 둘 다
TS_JQ="$(grep -o "jq -r --arg b \"\$b\" '[^']*'" "$KIT/files/scripts/ticket-state.sh" | sed "s/^jq -r --arg b \"\$b\" '//; s/'\$//")"
[[ -n "$TS_JQ" ]] || fail "ticket-state.sh 의 jq 필터를 찾지 못함"
out="$(jq -r --arg b issue-102 "$TS_JQ" <<<'[{"number":130,"state":"OPEN","headRefName":"issue-1020"},{"number":131,"state":"MERGED","headRefName":"issue-1020-x"},{"number":120,"state":"MERGED","headRefName":"issue-102"},{"number":121,"state":"CLOSED","headRefName":"issue-102-slug"}]')"
[[ "$out" == $'#120 MERGED issue-102\n#121 CLOSED issue-102-slug' ]] || fail "ticket-state.sh PR 필터: $out"
grep -qF 'git ls-remote --heads origin "refs/heads/${b}" "refs/heads/${b}-*"' "$KIT/files/scripts/ticket-state.sh" || fail "ticket-state.sh 원격 브랜치 조회가 issue-N 과 issue-N-* 둘 다 보지 않음"
grep -qE 'grep -E "/\$\{BRANCH_PREFIX:-issue-\}\$\{n\}\( \|-\|\$\)"' "$KIT/files/scripts/ticket-state.sh" || fail "ticket-state.sh 워크트리 조회 패턴이 바뀜"
echo "ok  티켓 PR 찾기(issue-N·issue-N-slug 는 잡고 issue-N0 은 안 잡음)·ticket-state 필터"

# #67: 멈춘 티켓이 루프 밖에서 병합되면 다음 실행이 시작할 때 그 티켓 몫을 정리하고 병합을 검증 창에 넣는다. 진짜 git(원격·워크트리·브랜치)에
# 가짜 gh·cmux 로 본다
SM="$(cd "$T" && pwd -P)/sweep"; mkdir -p "$SM/bin"
git -C "$SM" init -q --bare origin.git
git clone -q "$SM/origin.git" "$SM/repo" 2>/dev/null
smc() { git -C "$SM/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$1"; git -C "$SM/repo" rev-parse HEAD; }
S0="$(smc init)"; S1="$(smc 'merge #153')"; S2="$(smc later)"
git -C "$SM/repo" push -q origin HEAD:main 2>/dev/null; git -C "$SM/repo" fetch -q origin
{ sed -n '/^# ---------- 병합 뒤 검증 ----------/,/^# ---------- 티켓 기록 · 스펙 리포트 ----------/p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^# ---------- 병합된 티켓 정리 ----------/,/^# ---------- 티켓 하나 ----------/p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^worktree_drop() {/,/^}/p; /^cmux_j() /p; /^cmux_worktree_find() {/,/^}/p; /^cmux_worktree_sweep() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^backend_worktree_find() /p; /^backend_worktree_sweep() /p' "$KIT/files/scripts/ticket-loop.sh"; } > "$SM/fn.sh"
for f in ticket_cleanup stops_resolve sweep_merged sweep_merged_stops worktree_drop cmux_worktree_find cmux_worktree_sweep backend_worktree_find backend_worktree_sweep pm_add; do
  grep -q "^${f}() " "$SM/fn.sh" || fail "#67: ${f} 를 떼어 오지 못함"
done
cat > "$SM/bin/gh" <<'GH'
#!/usr/bin/env bash
printf "%s\x1e" "$@" | jq -Rsc '{cmd: "gh", args: (split("\u001e")[:-1])}' >> "$SM/calls.jsonl"
case "$1 ${2:-}" in
  "issue view") if [[ " ${CLOSED_IN:-} " == *" $3 "* ]]; then echo CLOSED; else echo OPEN; fi ;;
  "pr list") [[ "${FAIL_PRS:-0}" == 0 ]] || { echo "gh: HTTP 502" >&2; exit 1; }; cat "$SM/prs.json" ;;
  *) exit 0 ;;
esac
GH
cat > "$SM/bin/cmux" <<'CMUX'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "workspace list") [[ "${CMUX_DOWN:-0}" == 0 ]] || exit 1; jq -c '{window_id: "win1", workspaces: .}' "$SM/ws.json" ;;
  "workspace close") echo "$3" >> "$SM/closed"; jq --arg id "$3" 'map(select(.id != $id))' "$SM/ws.json" > "$SM/ws.n" && mv "$SM/ws.n" "$SM/ws.json" ;;
esac
CMUX
chmod +x "$SM/bin/gh" "$SM/bin/cmux"
SWT="$SM/wts/issue-153"
# $1 멈춤 기록 JSON(여럿이면 줄마다 하나), 나머지: 환경(VAR=값). 픽스처를 새로 만든다 — 워커 워크트리·cmux 워크스페이스(같은 경로 하나, 다른 저장소의
# 같은 이름 하나)·로컬 브랜치 둘·원격 브랜치. 출력은 로그 줄들과 마지막에 "PENDING=…|BASE=…|SPEC=…"
sweep_case() {
  local recs="$1" i=0 r; shift
  rm -rf "$SM/repo/.ticket-loop" "$SM/state.json" "$SM/closed" "$SM/wts"; : > "$SM/calls.jsonl"
  git -C "$SM/repo" worktree prune; git -C "$SM/repo" branch -D issue-153 issue-153-bot >/dev/null 2>&1 || true
  git -C "$SM/repo" worktree add -q -b issue-153 "$SWT" origin/main; git -C "$SWT" checkout -q -b issue-153-bot
  git -C "$SWT" push -q origin issue-153-bot 2>/dev/null; echo dirty > "$SWT/uncommitted"
  jq -n --arg p "$SWT" '[{id: "ws-153", custom_title: "issue-153", current_directory: $p}, {id: "ws-other", custom_title: "issue-153", current_directory: "/other/repo/issue-153"}]' > "$SM/ws.json"
  mkdir -p "$SM/repo/.ticket-loop/stops"
  while IFS= read -r r; do [[ -z "$r" ]] || { i=$((i + 1)); printf '%s\n' "$r" > "$SM/repo/.ticket-loop/stops/2026112$i-080705-x.json"; }; done <<<"$recs"
  echo '{"verdict":"halt"}' > "$SM/repo/.ticket-loop/stops/20261121-080705-x.verdict.json"
  (cd "$SM/repo" && env PATH="$SM/bin:$PATH" SM="$SM" "$@" bash -c '
    set -euo pipefail
    ROOT="$PWD"; MAIN_WT="$PWD"; OWNER_REPO=o/r; BASE_BRANCH=main; BRANCH_PREFIX=issue-; BACKEND=cmux; BACKEND_NAME=cmux; CMUX_CLI=cmux; WORKTREE_DIR="$SM/wts"
    IN_REVIEW_LABEL=in-review; STOPPED_LABEL=loop-stopped; RECORDS_FILE="$PWD/.ticket-loop/tickets.jsonl"; PARENT=""; CLOSED_SPECS="${CLOSED_SPECS:-}"
    POST_MERGE="${POST_MERGE:-1}"; POST_MERGE_EVERY=4; DRY_RUN="${DRY_RUN:-0}"; PM_STATE_FILE="$SM/state.json"
    log() { case "${1:-}" in title|step|ok|warn|err) [[ $# -lt 2 ]] || shift ;; esac; echo "$*"; }
    spec_of_ticket() { echo "${SPEC_OF:-0}"; }; close_spec_if_done() { echo "close_spec $1"; }; ci_expected() { [[ "${CI_EXPECTED:-1}" == 1 ]]; }
    source "$SM/fn.sh"
    [[ -z "${RECORDS:-}" ]] || printf "%s\n" "$RECORDS" > "$RECORDS_FILE"
    PM_BASE="${BASE_IN:-}"; PM_PENDING="${PENDING_IN:-}"
    sweep_merged
    echo "PENDING=$(tr "\t\n" ", " <<<"$PM_PENDING" | sed "s/ $//")|BASE=${PM_BASE}|SPEC=${PM_SPEC_COMPLETE}"' 2>&1)
}
srec() { jq -r "$1" "$SM/repo/.ticket-loop/stops/20261121-080705-x.json"; }
sgh() { jq -rs '[.[] | select(.cmd == "gh") | .args[0:2] | join(" ")] | join(",")' "$SM/calls.jsonl"; }
REC153="$(jq -cn --arg wt "$SWT" '{id: "a", kind: "usage_limit", mode: "manual", created_at: "2026-11-20T23:07:05Z", repo: "o/r", issue: 153, spec: 141, pr: null, worker_worktree: $wt, backend: "cmux"}')"
jq -n --arg c "$S1" '[{number: 167, headRefName: "issue-153-bot", mergeCommit: {oid: $c}, mergedAt: "2026-11-21T01:00:00Z"}, {number: 9, headRefName: "issue-1530", mergeCommit: {oid: "x"}, mergedAt: "2026-11-21T02:00:00Z"}]' > "$SM/prs.json"
# 루프 밖 병합: 같은 경로의 워크스페이스만 닫고(다른 저장소의 같은 이름은 둔다) 워크트리(커밋 안 된 파일이 있어도)·로컬 브랜치 둘·원격 브랜치를 지운다.
# 병합 커밋이 창에 들어가고(창의 시작은 그 부모) 라벨을 떼고 기록에 해결이 남는다
out="$(sweep_case "$REC153" CLOSED_IN=153)"
grep -qF "#153: PR #167 was merged outside the loop after the stop — cleaned up the cmux workspace, the worktree ${SWT}, local branch issue-153-bot, local branch issue-153, origin/issue-153-bot; queued for the post-merge check" <<<"$out" \
  || fail "#67: 루프 밖 병합의 정리 줄이 다르다: $out"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${S1}|BASE=${S0}|SPEC=" ]] || fail "#67: 병합이 검증 창에 들지 않음: $(tail -n 1 <<<"$out")"
[[ "$(cat "$SM/closed")" == ws-153 && ! -e "$SWT" ]] || fail "#67: 워크스페이스·워크트리 정리: $(cat "$SM/closed" 2>/dev/null) / $(ls "$SM/wts" 2>/dev/null)"
[[ -z "$(git -C "$SM/repo" branch --list issue-153 issue-153-bot)" && -z "$(git -C "$SM/repo" ls-remote --heads origin issue-153-bot)" ]] || fail "#67: 로컬·원격 브랜치가 남음"
[[ "$(srec '[.resolution, .resolved_pr, (.resolved_at | type), .kind] | join("|")')" == "merged-outside-loop|167|string|usage_limit" ]] || fail "#67: 멈춤 기록의 해결 표시: $(srec .)"
[[ "$(jq -c '.pending' "$SM/state.json")" == "[{\"issue\":153,\"pr\":167,\"commit\":\"${S1}\"}]" ]] || fail "#67: 창을 저장하지 않음: $(cat "$SM/state.json" 2>/dev/null)"
[[ "$(sgh)" == "issue view,pr list,issue edit,issue edit" ]] && grep -qF 'close_spec 141' <<<"$out" || fail "#67: 라벨 떼기·스펙 닫기 호출: $(sgh) / $out"
# 해결이 표시된 기록은 다음 실행이 다시 보지 않는다(gh 를 부르지 않는다)
: > "$SM/calls.jsonl"
out="$(cd "$SM/repo" && env PATH="$SM/bin:$PATH" SM="$SM" bash -c 'set -euo pipefail; ROOT="$PWD"; OWNER_REPO=o/r; log() { echo "$*"; }; source "$SM/fn.sh"; sweep_merged; echo END' 2>&1)"
[[ "$out" == END && ! -s "$SM/calls.jsonl" ]] || fail "#67: 해결된 기록을 다시 처리함: $out / $(sgh)"
# --dry-run: 무엇을 할지만 찍는다 — 닫지도 지우지도 창에 넣지도 기록을 고치지도 않는다
out="$(sweep_case "$REC153" CLOSED_IN=153 DRY_RUN=1)"
grep -qF "#153: PR #167 was merged outside the loop after the stop — a real run cleans up the cmux workspace, the worktree ${SWT}, local branch issue-153-bot, local branch issue-153, origin/issue-153-bot and queues the merge for the post-merge check" <<<"$out" \
  || fail "#67: --dry-run 줄이 다르다: $out"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" && ! -e "$SM/closed" && -f "$SWT/uncommitted" && "$(srec '.resolved_at')" == null && "$(sgh)" == "issue view,pr list" \
   && -n "$(git -C "$SM/repo" branch --list issue-153)" && -n "$(git -C "$SM/repo" ls-remote --heads origin issue-153-bot)" && ! -e "$SM/state.json" ]] \
  || fail "#67: --dry-run 이 무언가를 바꿈: $out / $(sgh)"
# 이슈가 열려 있거나(PR 이 열려 있음), 닫혔지만 병합된 PR 이 없으면 건드리지 않는다. 병합 PR 목록 조회가 실패해도 멈추지 않는다
out="$(sweep_case "$REC153")"
[[ "$out" == "PENDING=|BASE=|SPEC=" && -d "$SWT" && "$(srec '.resolved_at')" == null && "$(sgh)" == "issue view" ]] || fail "#67: 열린 이슈의 기록을 건드림: $out"
cp "$SM/prs.json" "$SM/prs.keep"; echo '[{"number": 9, "headRefName": "issue-1530", "mergeCommit": {"oid": "x"}, "mergedAt": "2026-11-21T02:00:00Z"}]' > "$SM/prs.json"
out="$(sweep_case "$REC153" CLOSED_IN=153)"
[[ "$out" == "PENDING=|BASE=|SPEC=" && -d "$SWT" && "$(srec '.resolved_at')" == null ]] || fail "#67: 병합 없이 닫힌 티켓의 기록을 건드림(issue-1530 은 #153 의 PR 이 아니다): $out"
mv "$SM/prs.keep" "$SM/prs.json"
out="$(sweep_case "$REC153" CLOSED_IN=153 FAIL_PRS=1)"
grep -qF 'could not list merged PRs (GitHub)' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" && -d "$SWT" ]] || fail "#67: PR 목록 조회 실패에서 멈추거나 지움: $out"
# 통과한 검증이 이미 덮은 병합(PM_BASE 의 조상)·이미 창에 있는 병합·CI 가 안 붙는 PR·검증이 꺼진 실행은 창에 넣지 않는다 — 정리와 해결 표시는 한다
out="$(sweep_case "$REC153" CLOSED_IN=153 BASE_IN="$S2")"
grep -qF '; a passed post-merge check already covers the merge' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=${S2}|SPEC=" && ! -e "$SWT" && "$(srec .resolution)" == merged-outside-loop ]] \
  || fail "#67: 이미 검증이 덮은 병합을 창에 넣음: $out"
out="$(sweep_case "$REC153" CLOSED_IN=153 PENDING_IN="$(printf '153\t167\t%s' "$S1")")"
grep -qF '; already waiting for the post-merge check' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${S1}|BASE=|SPEC=" ]] || fail "#67: 창에 있는 병합을 또 넣음: $out"
out="$(sweep_case "$REC153" CLOSED_IN=153 CI_EXPECTED=0)"
grep -qF '; not queued for the post-merge check (path excluded from CI)' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" ]] || fail "#67: CI 가 안 붙는 PR 을 창에 넣음: $out"
out="$(sweep_case "$REC153" CLOSED_IN=153 CI_EXPECTED=0 CLOSED_SPECS=" 141")"   # 스펙을 끝낸 병합은 문서 PR 이어도 넣고 스펙을 창에 적는다
[[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${S1}|BASE=${S0}|SPEC=141" ]] || fail "#67: 스펙을 끝낸 루프 밖 병합: $out"
out="$(sweep_case "$REC153" CLOSED_IN=153 POST_MERGE=0)"
grep -qF '; the post-merge check is off, so the merge is not queued for it' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" && ! -e "$SWT" ]] || fail "#67: 검증이 꺼진 실행: $out"
# 루프가 병합한 티켓의 기록(티켓 기록에 그 PR 의 merged — 병합 뒤 검증 실패로 멈춤 등): 창에 넣지 않고 라벨도 건드리지 않는다. 남은 것이 있으면
# 지우고, 없으면 조용히 해결만 표시한다
out="$(sweep_case "$REC153" CLOSED_IN=153 RECORDS='{"issue":153,"result":"merged","pr":167}')"
grep -qF '#153: PR #167 was merged by the loop, but an earlier stop left something behind — cleaned up the cmux workspace' <<<"$out" \
  && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" && ! -e "$SWT" && "$(srec .resolution)" == merged-by-loop && "$(sgh)" == "issue view,pr list" ]] || fail "#67: 루프가 병합한 티켓의 기록: $out / $(sgh)"
out="$(sweep_case "$REC153" CLOSED_IN=153 RECORDS='{"issue":153,"result":"merged","pr":160}')"   # 다른 PR 의 merged(다시 열린 이슈)는 루프 병합이 아니다
[[ "$(srec .resolution)" == merged-outside-loop ]] || fail "#67: 다른 PR 의 merged 기록을 루프 병합으로 봄: $out"
# 워크트리가 기록에 없으면(멈출 때 디렉터리가 없었다) 이름이 issue-N 인 등록된 워크트리를 찾는다. 다른 백엔드에서 멈춘 기록이면 워크스페이스는 사람에게 넘긴다
out="$(sweep_case "$(jq -c '.worker_worktree = null | .pr = 167' <<<"$REC153")" CLOSED_IN=153)"
[[ ! -e "$SWT" && "$(cat "$SM/closed")" == ws-153 ]] || fail "#67: 기록에 워크트리가 없을 때 찾지 못함: $out"
out="$(sweep_case "$(jq -c '.backend = "tmux"' <<<"$REC153")" CLOSED_IN=153)"
grep -qF '#153: the stop was recorded on the tmux backend and this run uses cmux' <<<"$out" && [[ ! -e "$SWT" ]] || fail "#67: 다른 백엔드의 기록: $out"
# cmux 앱이 답하지 않으면 기다리지 않는다 — 워크스페이스 없이 git 쪽만 지운다
out="$(sweep_case "$REC153" CLOSED_IN=153 CMUX_DOWN=1)"
grep -qF 'cleaned up the worktree' <<<"$out" && [[ ! -e "$SWT" ]] || fail "#67: cmux 가 답하지 않을 때: $out"
# 같은 이슈의 기록이 둘이면 둘 다 해결을 표시하고 한 번만 처리한다
out="$(sweep_case "$REC153"$'\n'"$(jq -c '.created_at = "2026-11-21T00:00:00Z" | .pr = 167' <<<"$REC153")" CLOSED_IN=153)"
[[ "$(grep -c 'was merged outside the loop' <<<"$out")" == 1 && "$(cat "$SM/repo/.ticket-loop/stops/"2026112?-080705-x.json | jq -s 'map(select(.resolution == "merged-outside-loop")) | length')" == 2 ]] \
  || fail "#67: 같은 이슈의 기록 둘: $out"
# 루프가 직접 병합하는 길도 같은 정리 함수를 쓰고, 병합 직후 그 티켓의 지난 멈춤 기록에 해결을 표시한다. 훑기는 대상 조회 앞이다
rt="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh")"
grep -qxF '  ticket_cleanup "${n}" "$branch" "${wt_path}" "$orca_branch" "${wt}"' <<<"$rt" && ! grep -q 'backend_worktree_remove\|branch -D' <<<"$rt" \
  && grep -q '^  stops_resolve "${n}" merged-by-loop "${pr}"' <<<"$rt" \
  && [[ "$(grep -n 'if ! merge_pr "${pr}"; then' <<<"$rt" | cut -d: -f1)" -lt "$(grep -n 'stops_resolve "${n}" merged-by-loop' <<<"$rt" | cut -d: -f1)" ]] \
  || fail "#67: run_ticket 이 ticket_cleanup·stops_resolve 를 쓰지 않는다"
grep -A2 '^backend_check$' "$KIT/files/scripts/ticket-loop.sh" | sed -n 3p | grep -q '^sweep_merged ' \
  && [[ "$(grep -n '^sweep_merged ' "$KIT/files/scripts/ticket-loop.sh" | head -n 1 | cut -d: -f1)" -lt "$(grep -n '^pick_rc=0; targets="$(pick_targets)"' "$KIT/files/scripts/ticket-loop.sh" | cut -d: -f1)" ]] \
  || fail "#67: 메인이 대상 조회 전에 훑지 않는다"
echo "ok  멈춘 뒤 루프 밖에서 병합된 티켓 정리·검증 창·해결 표시(#67)"

# #81: --no-merge 로 PR 만 연 티켓(병합 대기)이 루프 밖에서 병합되면 훑기가 그 티켓 몫을 정리하고 병합을 검증 창에 넣는다. 진짜 git(원격·워크트리·
# 브랜치)에 가짜 gh·cmux 로 본다. 픽스처: main 은 A0 ← M1(#153 의 병합, 둘째 부모 H1 = PR head) ← M2(#154 의 병합, 둘째 부모 H2)
AW="$(cd "$T" && pwd -P)/awaiting"; mkdir -p "$AW/bin"
git -C "$AW" init -q --bare origin.git
git clone -q "$AW/origin.git" "$AW/repo" 2>/dev/null
awg() { git -C "$AW/repo" -c user.name=t -c user.email=t@t "$@"; }
awg commit -q --allow-empty -m init; A0="$(awg rev-parse HEAD)"
awg checkout -q -b issue-153-bot; awg commit -q --allow-empty -m 'work #153'; H1="$(awg rev-parse HEAD)"
awg checkout -q -b issue-154-bot "$A0"; awg commit -q --allow-empty -m 'work #154'; H2="$(awg rev-parse HEAD)"
awg checkout -q main 2>/dev/null || awg checkout -q -b main "$A0"
awg merge -q --no-ff -m 'merge #153' "$H1"; M1="$(awg rev-parse HEAD)"
awg merge -q --no-ff -m 'merge #154' "$H2"; M2="$(awg rev-parse HEAD)"
awg push -q origin HEAD:main 2>/dev/null; awg fetch -q origin; awg branch -q -D issue-153-bot issue-154-bot
{ sed -n '/^# ---------- 병합 뒤 검증 ----------/,/^# ---------- 티켓 기록 · 스펙 리포트 ----------/p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^# ---------- 병합된 티켓 정리 ----------/,/^# ---------- 티켓 하나 ----------/p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^worktree_drop() {/,/^}/p; /^cmux_j() /p; /^cmux_worktree_find() {/,/^}/p; /^cmux_worktree_sweep() {/,/^}/p; /^cmux_workspace_close() /p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^cmux_workspaces_ok() /p; /^cmux_app_running() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^tmux_worktree_find() {/,/^}/p; /^tmux_worktree_sweep() {/,/^}/p; /^tmux_workspace_close() /p; /^tmux_workspaces_ok() /p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^orca_json() /p; /^orca_worktree_remove() /p; /^orca_worktree_find() /p; /^orca_worktree_sweep() {/,/^}/p; /^orca_workspace_close() /p; /^orca_workspaces_ok() /p; /^orca_app_running() /p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^backend_worktree_find() /p; /^backend_worktree_sweep() /p; /^backend_workspace_close() /p; /^backend_workspaces_ok() /p; /^progress_dirty() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh"; } > "$AW/fn.sh"
for f in sweep_merged sweep_merged_awaiting sweep_merged_stops sweep_flush awaiting_resolve ticket_cleanup progress_dirty pm_add cmux_workspace_close cmux_workspaces_ok cmux_app_running \
         tmux_worktree_sweep tmux_workspace_close tmux_workspaces_ok orca_worktree_sweep orca_workspace_close orca_workspaces_ok backend_workspace_close backend_workspaces_ok; do
  grep -q "^${f}() " "$AW/fn.sh" || fail "#81: ${f} 를 떼어 오지 못함"
done
# 가짜 gh: pr view 는 prs.json 의 그 PR 을 통째로, pr list 는 병합된 것만(멈춤 기록 쪽), issue view 는 CLOSED_IN 에 든 번호만 CLOSED. FAIL_PR·FAIL_ISSUE 는 조회 실패
cat > "$AW/bin/gh" <<'GH'
#!/usr/bin/env bash
printf "%s\x1e" "$@" | jq -Rsc '{cmd: "gh", args: (split("\u001e")[:-1])}' >> "$AW/calls.jsonl"
case "$1 ${2:-}" in
  "issue view") [[ " ${FAIL_ISSUE:-} " != *" $3 "* ]] || { echo "gh: HTTP 502" >&2; exit 1; }
                if [[ " ${CLOSED_IN:-} " == *" $3 "* ]]; then echo CLOSED; else echo OPEN; fi ;;
  "pr view") [[ " ${FAIL_PR:-} " != *" $3 "* ]] || { echo "gh: HTTP 502" >&2; exit 1; }
             jq -ce --argjson n "$3" '.[] | select(.number == $n)' "$AW/prs.json" ;;
  "pr list") jq -c '[.[] | select(.state == "MERGED")]' "$AW/prs.json" ;;
  *) exit 0 ;;
esac
GH
cat > "$AW/bin/cmux" <<'CMUX'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "workspace list") [[ "${CMUX_DOWN:-0}" == 0 ]] || exit 1; jq -c '{window_id: "win1", workspaces: .}' "$AW/ws.json" ;;
  "workspace close") [[ "${CMUX_DOWN:-0}" == 0 ]] || exit 1; echo "$3" >> "$AW/closed"
                     jq --arg id "$3" 'map(select(.id != $id))' "$AW/ws.json" > "$AW/ws.n" && mv "$AW/ws.n" "$AW/ws.json" ;;
esac
CMUX
# cmux 앱 프로세스가 있나(cmux_app_running)는 소켓을 쥔 프로세스를 lsof 로 본다 — CMUX_APP=0 이면 앱이 없다
printf '#!/usr/bin/env bash\n[[ "${CMUX_APP:-1}" == 1 ]] && echo 4242\n' > "$AW/bin/lsof"
# 가짜 tmux: 창 목록은 tmux-windows(id<탭>이름<탭>경로), kill-window 는 그 id 를 closed 에 적고 목록에서 뺀다
cat > "$AW/bin/tmux" <<'TMUX'
#!/usr/bin/env bash
case "$1" in
  list-windows) cat "$AW/tmux-windows" 2>/dev/null ;;
  kill-window) echo "$3" >> "$AW/closed"; awk -F'\t' -v id="$3" '$1 != id' "$AW/tmux-windows" > "$AW/tmux.n" && mv "$AW/tmux.n" "$AW/tmux-windows" ;;
esac
TMUX
# 가짜 orca: 부른 인자를 orca-calls 에 적는다. ORCA_DOWN=1 이면 앱이 답하지 않는다(repo list 실패, status 는 앱 pid 를 보인다)
cat > "$AW/bin/orca" <<'ORCA'
#!/usr/bin/env bash
echo "$*" >> "$AW/orca-calls"
case "$1 ${2:-}" in
  "repo list") [[ "${ORCA_DOWN:-0}" == 0 ]] || exit 1; echo '{"ok":true,"result":{"repos":[]}}' ;;
  "status "*|"status") echo '{"ok":true,"result":{"app":{"running":true,"pid":77}}}' ;;
  "worktree rm") [[ "${ORCA_DOWN:-0}" == 0 ]] || exit 1; case "$4" in id:*|path:*) git -C "$AW/repo" worktree remove --force "${4#*:}" 2>/dev/null ;; esac; echo '{"ok":true}' ;;
esac
ORCA
chmod +x "$AW/bin/gh" "$AW/bin/cmux" "$AW/bin/lsof" "$AW/bin/tmux" "$AW/bin/orca"
AWD="$AW/repo/.git/ticket-loop-awaiting-merge"
awt() { printf '%s/wts/issue-%s' "$AW" "$1"; }                       # 이슈 $1 의 워커 워크트리
awrec() { jq -r "$2" "$AWD/20261225-10150$(( $1 % 10 ))-$1.json"; }   # 이슈 $1 의 병합 대기 기록에서 $2
awgh() { jq -rs '[.[] | select(.cmd == "gh") | .args[0:2] | join(" ")] | join(",")' "$AW/calls.jsonl"; }
# 픽스처를 새로 만든다 — 이슈마다 워커 워크트리(브랜치 issue-N → 워커가 만든 issue-N-bot, HEAD 는 PR head)·원격 브랜치·cmux 워크스페이스(같은 경로)·
# 병합 대기 기록. 다른 저장소의 같은 이름 워크스페이스도 하나 둔다. $@ 이슈 번호(153·154)
aw_reset() {
  local n head
  rm -rf "$AW/repo/.ticket-loop" "$AWD" "$AW/state.json" "$AW/closed" "$AW/wts" "$AW/orca-calls"; : > "$AW/calls.jsonl"; echo '[]' > "$AW/ws.json"; : > "$AW/tmux-windows"
  awg worktree prune
  for n in 153 154; do awg branch -q -D "issue-$n" "issue-$n-bot" >/dev/null 2>&1 || true; awg push -q origin --delete "issue-$n-bot" >/dev/null 2>&1 || true; done
  for n in "$@"; do
    head="$H1"; [[ "$n" == 153 ]] || head="$H2"
    awg worktree add -q -b "issue-$n" "$(awt "$n")" "$A0"; git -C "$(awt "$n")" checkout -q -b "issue-$n-bot"; git -C "$(awt "$n")" reset -q --hard "$head"
    git -C "$(awt "$n")" push -q origin "issue-$n-bot" 2>/dev/null
    jq --arg id "ws-$n" --arg t "issue-$n" --arg p "$(awt "$n")" '. + [{id: $id, custom_title: $t, current_directory: $p}]' "$AW/ws.json" > "$AW/ws.n" && mv "$AW/ws.n" "$AW/ws.json"
    mkdir -p "$AWD"
    jq -n --argjson n "$n" --argjson pr "$(( n + 14 ))" --arg wt "$(awt "$n")" --arg ws "ws-$n" --arg ci "$head" '
      {id: "20261225-10150\($n % 10)-\($n)", created_at: "2026-12-25T01:15:0\($n % 10)Z", repo: "o/r", issue: $n, pr: $pr, spec: 141, worker_worktree: $wt,
       worktree_branch: "issue-\($n)", backend: "cmux", workspace: $ws, ci_head: $ci, resolved_at: null, resolution: null, resolved_pr: null}' > "$AWD/20261225-10150$(( n % 10 ))-$n.json"
  done
  jq '. + [{id: "ws-other", custom_title: "issue-153", current_directory: "/other/repo/issue-153"}]' "$AW/ws.json" > "$AW/ws.n" && mv "$AW/ws.n" "$AW/ws.json"
}
# PR 목록 — #167(이슈 153)·#168(이슈 154). $1·$2 는 각 PR 의 상태(MERGED | OPEN | CLOSED)
aw_prs() {
  jq -n --arg s1 "${1:-MERGED}" --arg s2 "${2:-MERGED}" --arg h1 "$H1" --arg h2 "$H2" --arg m1 "$M1" --arg m2 "$M2" '
    def pr($n; $b; $s; $h; $m; $at): {number: $n, state: $s, headRefName: $b, headRefOid: $h}
      + (if $s == "MERGED" then {mergeCommit: {oid: $m}, mergedAt: $at} else {mergeCommit: null, mergedAt: null} end);
    [pr(167; "issue-153-bot"; $s1; $h1; $m1; "2026-12-25T02:00:00Z"), pr(168; "issue-154-bot"; $s2; $h2; $m2; "2026-12-25T03:00:00Z")]' > "$AW/prs.json"
}
# 훑기를 돌린다 — 환경(VAR=값 …). SWEEPS 번(기본 1) 같은 실행 안에서 되풀이한다. 출력은 로그 줄들과 마지막에 "PENDING=…|BASE=…|SPEC=…"
aw_run() {
  (cd "$AW/repo" && env PATH="$AW/bin:$PATH" AW="$AW" "$@" bash -c '
    set -euo pipefail
    ROOT="$PWD"; MAIN_WT="$PWD"; OWNER_REPO=o/r; BASE_BRANCH=main; BRANCH_PREFIX=issue-; BACKEND="${BACKEND:-cmux}"; BACKEND_NAME="$BACKEND"; WORKTREE_DIR="$AW/wts"
    CMUX_CLI=cmux; CMUX_SOCKET_PATH="$AW/cmux.sock"; TMUX_CLI=tmux; TMUX_DIR="$AW/tmux-dir"; ORCA_CLI=orca
    IN_REVIEW_LABEL=in-review; STOPPED_LABEL=loop-stopped; RECORDS_FILE="$PWD/.ticket-loop/tickets.jsonl"; PARENT=""; CLOSED_SPECS="${CLOSED_SPECS:-}"
    POST_MERGE="${POST_MERGE:-1}"; POST_MERGE_EVERY=4; DRY_RUN="${DRY_RUN:-0}"; PM_STATE_FILE="$AW/state.json"; AWAIT_DIR="$PWD/.git/ticket-loop-awaiting-merge"
    log() { case "${1:-}" in title|step|ok|warn|err) [[ $# -lt 2 ]] || shift ;; esac; echo "$*"; }
    spec_of_ticket() { echo "${SPEC_OF:-0}"; }; close_spec_if_done() { echo "close_spec $1"; }; ci_expected() { [[ "${CI_EXPECTED:-1}" == 1 ]]; }
    source "$AW/fn.sh"
    eval "${AFTER_SOURCE:-}"
    PM_BASE="${BASE_IN:-}"; PM_PENDING="${PENDING_IN:-}"
    for (( i = 0; i < ${SWEEPS:-1}; i++ )); do [[ $i -eq 0 ]] || echo "--- sweep $((i + 1))"; eval "${BETWEEN:-}"; sweep_merged; done
    echo "PENDING=$(tr "\t\n" ", " <<<"$PM_PENDING" | sed "s/ $//")|BASE=${PM_BASE}|SPEC=${PM_SPEC_COMPLETE}"' 2>&1)
}
aw_gone() { [[ ! -e "$(awt "$1")" && -z "$(awg branch --list "issue-$1" "issue-$1-bot")" && -z "$(awg ls-remote --heads origin "issue-$1-bot")" ]]; }   # 이슈 $1 의 워크트리·브랜치가 다 지워졌나
aw_kept() { [[ -d "$(awt "$1")" && -n "$(awg branch --list "issue-$1")" && -n "$(awg branch --list "issue-$1-bot")" && -n "$(awg ls-remote --heads origin "issue-$1-bot")" ]]; }   # 그대로 남았나

# 병합됐고 이슈가 닫혔다: 기록의 워크스페이스(다른 저장소의 같은 이름은 둔다)·워크트리·로컬 브랜치 둘·원격 브랜치를 지우고, in-review 라벨을 떼고, 스펙을
# 닫아 보고, 병합을 CI 확인 head 와 함께 창에 넣고(창의 시작은 그 병합의 부모), 기록에 해결을 표시한다
aw_reset 153; aw_prs MERGED OPEN
out="$(aw_run CLOSED_IN=153)"
grep -qxF "#153: PR #167 was merged outside the loop after --no-merge — cleaned up the cmux workspace, the worktree $(awt 153), local branch issue-153-bot, local branch issue-153, origin/issue-153-bot; queued for the post-merge check" <<<"$out" \
  || fail "#81: 병합 대기 티켓의 정리 줄이 다르다: $out"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1},${H1}|BASE=${A0}|SPEC=" ]] || fail "#81: 병합이 CI 확인 head 와 함께 검증 창에 들지 않음: $(tail -n 1 <<<"$out")"
[[ "$(cat "$AW/closed")" == ws-153 ]] && aw_gone 153 || fail "#81: 워크스페이스·워크트리·브랜치 정리: $(cat "$AW/closed" 2>/dev/null) / $(ls "$AW/wts" 2>/dev/null) / $(awg branch --list)"
[[ "$(awrec 153 '[.resolution, .resolved_pr, (.resolved_at | type), .ci_head] | join("|")')" == "merged-outside-loop|167|string|${H1}" ]] || fail "#81: 병합 대기 기록의 해결 표시: $(awrec 153 .)"
[[ "$(jq -c '.pending' "$AW/state.json")" == "[{\"issue\":153,\"pr\":167,\"commit\":\"${M1}\",\"ci_head\":\"${H1}\"}]" ]] || fail "#81: 창을 저장하지 않음: $(cat "$AW/state.json" 2>/dev/null)"
[[ "$(awgh)" == "pr view,issue view,issue edit,issue edit" ]] && grep -qxF 'close_spec 141' <<<"$out" \
  && jq -es 'any(.[]; .args == ["issue", "edit", "153", "--remove-label", "in-review"])' "$AW/calls.jsonl" >/dev/null || fail "#81: 라벨 떼기·스펙 닫기 호출: $(awgh) / $out"
echo "ok  병합 대기 티켓이 루프 밖에서 병합되면 훑기가 정리·검증 창·해결 표시(#81)"

# 해결이 표시된 기록은 다음 훑기가 다시 보지 않는다(GitHub 를 부르지 않는다). 기록 디렉터리가 없어도 같다
: > "$AW/calls.jsonl"; out="$(aw_run CLOSED_IN=153)"
[[ "$out" == "PENDING=|BASE=|SPEC=" && ! -s "$AW/calls.jsonl" ]] || fail "#81: 해결된 병합 대기 기록을 다시 처리함: $out / $(awgh)"
rm -rf "$AWD"; out="$(aw_run CLOSED_IN=153)"; [[ "$out" == "PENDING=|BASE=|SPEC=" && ! -s "$AW/calls.jsonl" ]] || fail "#81: 기록이 없는데 GitHub 를 부름: $out / $(awgh)"
# 건드리지 않는 것: PR 이 열려 있음, 병합 없이 닫힘, 병합됐는데 이슈가 열려 있음 — 기록·워크스페이스·워크트리·브랜치가 그대로다. PR 이 병합되지 않았으면 이슈는 묻지도 않는다
for c in "OPEN|153|pr view" "CLOSED|153|pr view" "MERGED||pr view,issue view"; do
  IFS='|' read -r st closed calls <<<"$c"
  aw_reset 153; aw_prs "$st" OPEN
  out="$(aw_run CLOSED_IN="$closed")"
  [[ "$out" == "PENDING=|BASE=|SPEC=" && ! -e "$AW/closed" && "$(awrec 153 .resolved_at)" == null && "$(awgh)" == "$calls" ]] && aw_kept 153 || fail "#81: 건드리면 안 되는 병합 대기 티켓(PR ${st}, 닫힌 이슈 '${closed}'): $out / $(awgh)"
done
# GitHub 조회가 실패하면 경고 한 줄 뒤 그 기록을 건너뛴다(멈추지 않는다) — 다음 훑기가 다시 본다
aw_reset 153 154; aw_prs MERGED MERGED
out="$(aw_run CLOSED_IN='153 154' FAIL_PR=167)"
grep -qxF '#153: could not look up PR #167 (GitHub) — its awaiting-merge record is left for the next sweep' <<<"$out" && grep -q '^#154: PR #168 was merged outside the loop after --no-merge — cleaned up ' <<<"$out" \
  && [[ "$(awrec 153 .resolved_at)" == null && "$(awrec 154 .resolution)" == merged-outside-loop ]] && aw_kept 153 && aw_gone 154 || fail "#81: PR 조회 실패 — 그 기록만 건너뛰어야 한다: $out"
out="$(aw_run CLOSED_IN='153 154' FAIL_ISSUE=153)"
grep -qxF '#153: could not look up the issue (GitHub) — its awaiting-merge record is left for the next sweep' <<<"$out" && [[ "$(awrec 153 .resolved_at)" == null ]] && aw_kept 153 || fail "#81: 이슈 조회 실패: $out"
# 같은 이슈의 미해결 기록이 둘이면(앞 PR #160 은 병합 없이 닫힘) 병합된 PR 의 기록으로 한 번만 처리하고 둘 다 해결을 표시한다
aw_reset 153; aw_prs MERGED OPEN
jq '. + [{number: 160, state: "CLOSED", headRefName: "issue-153", headRefOid: "x", mergeCommit: null, mergedAt: null}]' "$AW/prs.json" > "$AW/prs.n" && mv "$AW/prs.n" "$AW/prs.json"
jq '.id = "20261224-090000-153" | .created_at = "2026-12-24T00:00:00Z" | .pr = 160 | .workspace = "ws-old"' "$AWD/20261225-101503-153.json" > "$AWD/20261224-090000-153.json"
out="$(aw_run CLOSED_IN=153)"
[[ "$(grep -c 'was merged outside the loop after --no-merge' <<<"$out")" == 1 && "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1},${H1}|BASE=${A0}|SPEC=" ]] \
  && [[ "$(cat "$AWD"/*-153.json | jq -rs 'map("\(.resolution)|\(.resolved_pr)") | join(",")')" == "merged-outside-loop|167,merged-outside-loop|167" && "$(cat "$AW/closed")" == ws-153 ]] && aw_gone 153 \
  || fail "#81: 같은 이슈의 병합 대기 기록 둘: $out / $(cat "$AWD"/*-153.json | jq -c .)"
# 검증이 꺼진 실행은 창에 넣지 않고(정리·해결 표시는 한다), CI 가 붙지 않는 PR 도 넣지 않는다. 기록의 CI 확인 head 가 없으면 그 칸 없이 넣는다
aw_reset 153; aw_prs MERGED OPEN; out="$(aw_run CLOSED_IN=153 POST_MERGE=0)"
grep -qF '; the post-merge check is off, so the merge is not queued for it' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" ]] && aw_gone 153 || fail "#81: 검증이 꺼진 실행: $out"
aw_reset 153; out="$(aw_run CLOSED_IN=153 CI_EXPECTED=0)"
grep -qF '; not queued for the post-merge check (path excluded from CI)' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" ]] || fail "#81: CI 가 안 붙는 PR 을 창에 넣음: $out"
aw_reset 153; jq '.ci_head = null' "$AWD/20261225-101503-153.json" > "$AW/rec.n" && mv "$AW/rec.n" "$AWD/20261225-101503-153.json"; out="$(aw_run CLOSED_IN=153)"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1}|BASE=${A0}|SPEC=" ]] || fail "#81: CI 확인 head 가 없는 기록: $out"
# 다른 백엔드에서 남긴 기록이면 그쪽 워크스페이스는 알리기만 한다. cmux 앱이 떠 있는데 답하지 않으면(앱이 멈춤) 그 티켓을 다음 훑기로 미룬다 — git 쪽만
# 지우고 해결로 표시하면 워크스페이스와 워커 프로세스가 영영 남는다. 앱이 답하면 그때 정리한다. 앱이 아예 없으면 살아 있는 워크스페이스도 없으니 git 쪽을
# 지운다. 워크스페이스가 그 경로에 있지 않아도(지금 디렉터리를 옮김) 기록의 id 로 닫는다
aw_reset 153; jq '.backend = "tmux"' "$AWD/20261225-101503-153.json" > "$AW/rec.n" && mv "$AW/rec.n" "$AWD/20261225-101503-153.json"; out="$(aw_run CLOSED_IN=153)"
grep -qxF '#153: the awaiting-merge record was written on the tmux backend and this run uses cmux — if a tmux workspace is still open for it, close it yourself' <<<"$out" && aw_gone 153 || fail "#81: 다른 백엔드의 기록: $out"
aw_reset 153; out="$(aw_run CLOSED_IN=153 CMUX_DOWN=1)"
grep -qxF '#153: PR #167 was merged outside the loop after --no-merge, but the cmux app is not answering — what the ticket left is cleaned up at the next sweep' <<<"$out" \
  && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" && ! -e "$AW/closed" && "$(awrec 153 '[.resolved_at, .merge_seen_at] | join("|")')" == "|" && "$(awgh)" == "pr view,issue view" ]] && aw_kept 153 \
  || fail "#81: cmux 앱이 답하지 않는데 그 티켓을 미루지 않음: $out / $(awgh)"
out="$(aw_run CLOSED_IN=153)"
grep -q '^#153: PR #167 was merged outside the loop after --no-merge — cleaned up the cmux workspace, ' <<<"$out" && [[ "$(cat "$AW/closed")" == ws-153 && "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1},${H1}|BASE=${A0}|SPEC=" ]] && aw_gone 153 \
  || fail "#81: 앱이 다시 답한 뒤의 훑기가 정리하지 않음: $out"
aw_reset 153; out="$(aw_run CLOSED_IN=153 CMUX_DOWN=1 CMUX_APP=0)"
grep -qF "cleaned up the worktree $(awt 153), local branch" <<<"$out" && [[ ! -e "$AW/closed" && "$(awrec 153 .resolution)" == merged-outside-loop ]] && aw_gone 153 || fail "#81: cmux 앱이 없을 때(닫을 워크스페이스가 없다): $out"
aw_reset 153; jq 'map(if .id == "ws-153" then .current_directory = "/somewhere/else" else . end)' "$AW/ws.json" > "$AW/ws.n" && mv "$AW/ws.n" "$AW/ws.json"; out="$(aw_run CLOSED_IN=153)"
[[ "$(cat "$AW/closed")" == ws-153 ]] && aw_gone 153 || fail "#81: 기록의 워크스페이스 id 로 닫지 않음: $(cat "$AW/closed" 2>/dev/null) / $out"
# tmux: 그 워크트리 경로의 창을 닫는다. 기록의 창 id(@7)는 tmux 서버가 다시 뜨면 다른 창이라 그 id 로는 닫지 않는다 — @7 은 남의 창이다
aw_reset 153; jq '.backend = "tmux" | .workspace = "@7"' "$AWD/20261225-101503-153.json" > "$AW/rec.n" && mv "$AW/rec.n" "$AWD/20261225-101503-153.json"
printf '@7\tsomeone-else\t/other/project\n@9\tissue-153 [review]\t%s\n' "$(awt 153)" > "$AW/tmux-windows"
out="$(aw_run CLOSED_IN=153 BACKEND=tmux)"
grep -q '^#153: PR #167 was merged outside the loop after --no-merge — cleaned up the tmux workspace, the worktree ' <<<"$out" && [[ "$(cat "$AW/closed")" == "@9" && "$(cut -f1 "$AW/tmux-windows")" == "@7" ]] && aw_gone 153 \
  || fail "#81: tmux 창 정리(경로로 찾은 창만, 기록의 낡은 id 는 닫지 않는다): $(cat "$AW/closed" 2>/dev/null) / $out"
# Orca: 기록의 워크트리 id 로 지우고(워크트리가 곧 워크스페이스다) 경로로 한 번 더 본다. 앱이 답하지 않으면 미룬다
aw_reset 153; jq --arg ws "repo1::$(awt 153)" '.backend = "orca" | .workspace = $ws' "$AWD/20261225-101503-153.json" > "$AW/rec.n" && mv "$AW/rec.n" "$AWD/20261225-101503-153.json"
out="$(aw_run CLOSED_IN=153 BACKEND=orca ORCA_DOWN=1)"
grep -qF 'but the orca app is not answering — what the ticket left is cleaned up at the next sweep' <<<"$out" && [[ "$(awrec 153 .resolved_at)" == null ]] && aw_kept 153 || fail "#81: Orca 앱이 답하지 않는데 미루지 않음: $out"
out="$(aw_run CLOSED_IN=153 BACKEND=orca)"
grep -q '^#153: PR #167 was merged outside the loop after --no-merge — cleaned up the worktree ' <<<"$out" && grep -qxF "worktree rm --worktree id:repo1::$(awt 153) --force --json" "$AW/orca-calls" \
  && grep -qxF "worktree rm --worktree path:$(awt 153) --force --json" "$AW/orca-calls" && [[ "$(awrec 153 .resolution)" == merged-outside-loop ]] && aw_gone 153 || fail "#81: Orca 워크트리 정리(기록의 id, 그다음 경로): $(cat "$AW/orca-calls" 2>/dev/null) / $out"
echo "ok  병합 대기 훑기 — 열린 PR·병합 없이 닫힘·열린 이슈는 그대로, 조회 실패·앱 무응답은 미룸, 해결된 기록은 다시 안 봄, 기록 둘·백엔드 셋(#81)"

# 워크트리를 남기는 경우(#81): 병합 대기 티켓의 워크트리는 사람이 이어 쓰라고 남긴 것이라 지우기 전에 본다. 커밋 안 된 변경(추적 파일·무시되지 않는
# 미추적 파일)이나 PR head 에 없는 커밋이 있으면 워크스페이스·워크트리·로컬·원격 브랜치를 모두 그대로 두고 경고 한 줄. 라벨·스펙·검증 창은 하고
# 기록은 미해결로 둔다. 같은 실행의 다음 훑기는 경고를 되풀이하지 않고 병합을 창에 또 넣지 않는다
KEEP_HOW='The next sweep cleans up once the worktree is clean at the PR head (stash that work or push it to another branch, or discard it — a commit left here keeps it) or once you remove the worktree. See: bash scripts/ticket-state.sh 153'
KEEP_TAIL="leaving the workspace, the worktree and the branches as they are (queued for the post-merge check). ${KEEP_HOW}"
echo ignored.log >> "$AW/repo/.git/info/exclude"
aw_reset 153; aw_prs MERGED OPEN
echo wip > "$(awt 153)/notes.txt"; echo x > "$(awt 153)/ignored.log"
out="$(aw_run CLOSED_IN=153 SWEEPS=2)"
[[ "$(grep -c 'was merged outside the loop after --no-merge' <<<"$out")" == 1 ]] \
  && grep -qxF "#153: PR #167 was merged outside the loop after --no-merge, but its worktree $(awt 153) has 1 uncommitted file (notes.txt) — ${KEEP_TAIL}" <<<"$out" \
  || fail "#81: 커밋 안 된 변경이 있는 워크트리의 경고(같은 실행에서 한 번): $out"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1},${H1}|BASE=${A0}|SPEC=" && ! -e "$AW/closed" && -f "$(awt 153)/notes.txt" ]] && aw_kept 153 \
  && [[ "$(awrec 153 '[.resolved_at, (.merge_seen_at | type)] | join("|")')" == "|string" ]] || fail "#81: 남긴 워크트리 — 아무것도 지우지 않고 병합은 창에 한 번, 기록은 미해결: $out / $(awrec 153 -c)"
[[ "$(awgh)" == "pr view,issue view,issue edit,issue edit,pr view,issue view" && "$(grep -c '^close_spec 141$' <<<"$out")" == 1 ]] || fail "#81: 남긴 워크트리 — 라벨·스펙 닫기는 한 번만: $(awgh) / $out"
# 뒤의 실행도 그대로면 다시 한 번 알리고(실행마다 한 번), 그 병합을 창에 다시 넣지 않는다(이미 다룬 병합이다)
out="$(aw_run CLOSED_IN=153)"
grep -qF "has 1 uncommitted file (notes.txt) — leaving the workspace, the worktree and the branches as they are. ${KEEP_HOW}" <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" ]] && aw_kept 153 \
  || fail "#81: 뒤의 실행에서 그대로인 워크트리: $out"
# 그 변경을 그 워크트리에 커밋만 해 두면 여전히 남긴다(PR head 에 없는 커밋 — 정리는 그 브랜치를 지운다). 이유가 바뀌었으니 같은 실행에서도 한 번 더 알린다
out="$(aw_run CLOSED_IN=153 SWEEPS=3 BETWEEN='[[ $i -ne 1 ]] || { git -C "$AW/wts/issue-153" add notes.txt; git -C "$AW/wts/issue-153" -c user.name=t -c user.email=t@t commit -q -m wip; }')"
[[ "$(grep -c 'was merged outside the loop after --no-merge' <<<"$out")" == 2 ]] && grep -qF 'has 1 uncommitted file (notes.txt) — leaving' <<<"$out" \
  && [[ "$(sed -n '/^--- sweep 2/,/^--- sweep 3/p' <<<"$out" | sed -n 2p)" == "#153: PR #167 was merged outside the loop after --no-merge, but its worktree $(awt 153) has 1 commit not in the head of PR #167 — leaving the workspace, the worktree and the branches as they are. ${KEEP_HOW}" ]] && aw_kept 153 \
  || fail "#81: 커밋만 해 둔 워크트리(이유가 바뀌면 한 번 더, 같은 이유는 되풀이하지 않음): $out"
git -C "$(awt 153)" reset -q --soft "$H1"; git -C "$(awt 153)" reset -q -- notes.txt
# 그 변경을 치운 뒤의 훑기가 나머지를 정리하고 해결을 표시한다(같은 실행의 다음 훑기에서도). 무시된 파일은 남길 이유가 아니다
out="$(aw_run CLOSED_IN=153 SWEEPS=2 BETWEEN='[[ $i -eq 0 ]] || rm -f "$AW/wts/issue-153/notes.txt"')"
[[ "$(sed -n '/^--- sweep 2/,$p' <<<"$out" | sed -n 2p)" == "#153: PR #167 was merged outside the loop after --no-merge — cleaned up the cmux workspace, the worktree $(awt 153), local branch issue-153-bot, local branch issue-153, origin/issue-153-bot" ]] \
  && [[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" && "$(awrec 153 .resolution)" == merged-outside-loop && "$(cat "$AW/closed")" == ws-153 ]] && aw_gone 153 || fail "#81: 변경을 치운 뒤의 훑기: $out"
# 변경 파일이 넷이면 이름 셋과 나머지 수. 추적 파일의 수정도 센다
aw_reset 153; for f in a b c d; do echo x > "$(awt 153)/$f.txt"; done; out="$(aw_run CLOSED_IN=153)"
grep -qF 'has 4 uncommitted files (a.txt, b.txt, c.txt +1 more) — leaving' <<<"$out" && aw_kept 153 || fail "#81: 변경 파일 넷의 경고: $out"
# PR head 에 없는 커밋(올리지 않은 커밋)이 있으면 남긴다
aw_reset 153; git -C "$(awt 153)" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'local only'; git -C "$(awt 153)" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'local only 2'
out="$(aw_run CLOSED_IN=153)"
grep -qF "but its worktree $(awt 153) has 2 commits not in the head of PR #167 — leaving" <<<"$out" && aw_kept 153 && [[ "$(awrec 153 .resolved_at)" == null ]] || fail "#81: 올리지 않은 커밋이 있는 워크트리: $out"
# HEAD 가 PR head 보다 뒤처졌을 뿐이면(PR 브랜치에 "Update branch" 커밋 — 로컬에 없는 커밋이라 받아 와서 본다) 정리한다
aw_reset 153; git clone -q "$AW/origin.git" "$AW/other" 2>/dev/null
git -C "$AW/other" -c user.name=t -c user.email=t@t checkout -q -b up "$H1" 2>/dev/null; git -C "$AW/other" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'Update branch'
U1="$(git -C "$AW/other" rev-parse HEAD)"; git -C "$AW/other" push -q origin "HEAD:refs/pull/167/head" 2>/dev/null; rm -rf "$AW/other"
! awg cat-file -e "${U1}^{commit}" 2>/dev/null || fail "#81 픽스처: Update branch 커밋이 이미 로컬에 있다"
jq --arg u "$U1" 'map(if .number == 167 then .headRefOid = $u else . end)' "$AW/prs.json" > "$AW/prs.n" && mv "$AW/prs.n" "$AW/prs.json"
out="$(aw_run CLOSED_IN=153)"
grep -q '^#153: PR #167 was merged outside the loop after --no-merge — cleaned up ' <<<"$out" && aw_gone 153 || fail "#81: PR head 보다 뒤처졌을 뿐인 워크트리를 남김: $out"
# PR head 를 끝내 읽지 못하면(판정 불가) 남긴다
aw_reset 153; jq 'map(if .number == 167 then .headRefOid = "0123456789012345678901234567890123456789" else . end)' "$AW/prs.json" > "$AW/prs.n" && mv "$AW/prs.n" "$AW/prs.json"
out="$(aw_run CLOSED_IN=153)"
grep -qF 'has commits the loop could not compare with the head of PR #167 — leaving' <<<"$out" && aw_kept 153 || fail "#81: PR head 를 읽지 못할 때 워크트리를 지움: $out"
aw_prs MERGED OPEN
# 워크트리 디렉터리가 이미 없으면(사람이 직접 지움) 판정 없이 나머지를 정리한다
aw_reset 153; echo wip > "$(awt 153)/notes.txt"; awg worktree remove --force "$(awt 153)"
out="$(aw_run CLOSED_IN=153)"
grep -qxF '#153: PR #167 was merged outside the loop after --no-merge — cleaned up the cmux workspace, local branch issue-153-bot, local branch issue-153, origin/issue-153-bot; queued for the post-merge check' <<<"$out" \
  && [[ "$(cat "$AW/closed")" == ws-153 && "$(awrec 153 .resolution)" == merged-outside-loop ]] && aw_gone 153 || fail "#81: 워크트리가 이미 없을 때: $out"
echo "ok  병합 대기 훑기 — 커밋 안 된 변경·올리지 않은 커밋이 있는 워크트리는 남기고 한 번 알림, 치운 뒤 정리, 뒤처진 HEAD 는 정리(#81)"

# 한 번의 훑기가 창에 넣는 병합이 여럿이면 병합된 순서대로 넣는다(병합 대기 쪽과 멈춤 기록 쪽을 한데 모아) — 창의 시작이 이른 쪽 병합의 부모여야
# 이분 탐색 범위에 모두 든다. #153 은 멈춤 기록(먼저 병합된 M1), #154 는 병합 대기 기록(나중에 병합된 M2): 훑기는 병합 대기 쪽을 먼저 보지만 창에는 #153 이 먼저다
aw_stop_rec() {   # 이슈 $1 의 병합 대기 기록을 본떠 멈춤 기록을 만든다(PR 은 모른다 — 브랜치 이름으로 찾는다)
  mkdir -p "$AW/repo/.ticket-loop/stops"
  jq '{id: "s\(.issue)", kind: "usage_limit", mode: "manual", created_at: "2026-12-24T00:00:00Z", repo, issue, spec, pr: null, worker_worktree, backend}' \
    "$AWD/20261225-10150$(( $1 % 10 ))-$1.json" > "$AW/repo/.ticket-loop/stops/20261224-090000-$1.json"
}
aw_reset 153 154; aw_prs MERGED MERGED; aw_stop_rec 153; rm -f "$AWD/20261225-101503-153.json"
out="$(aw_run CLOSED_IN='153 154')"
[[ "$(grep -c 'was merged outside the loop' <<<"$out")" == 2 ]] && grep -q '^#153: PR #167 was merged outside the loop after the stop — cleaned up ' <<<"$out" && grep -q '^#154: PR #168 was merged outside the loop after --no-merge — cleaned up ' <<<"$out" \
  && [[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1} 154,168,${M2},${H2}|BASE=${A0}|SPEC=" ]] && aw_gone 153 && aw_gone 154 \
  || fail "#81: 한 번의 훑기가 넣는 병합 둘의 순서·창의 시작: $out"
# 병합 대기 기록 둘도 병합된 순서다(이슈 번호 순이 아니라) — #154 의 PR 이 먼저 병합됐다고 하면 #154 가 먼저 든다
aw_reset 153 154; jq 'map(if .number == 168 then .mergedAt = "2026-12-25T01:30:00Z" else . end)' "$AW/prs.json" > "$AW/prs.n" && mv "$AW/prs.n" "$AW/prs.json"
out="$(aw_run CLOSED_IN='153 154')"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=154,168,${M2},${H2} 153,167,${M1},${H1}|BASE=${M1}|SPEC=" ]] || fail "#81: 병합 대기 기록 둘의 병합 순서: $out"
aw_prs MERGED MERGED
# 같은 티켓에 멈춤 기록도 남아 있으면(멈춘 뒤 --no-merge 로 다시 돌림) 병합 대기 쪽이 맡는다: 한 번만 처리하고 두 기록 모두 해결을 표시한다.
# 워크트리를 남길 때는 멈춤 기록 쪽도 그 티켓을 지우지 않는다(그쪽은 묻지 않고 지운다)
aw_reset 153; aw_stop_rec 153
out="$(aw_run CLOSED_IN=153)"
[[ "$(grep -c 'was merged outside the loop' <<<"$out")" == 1 ]] && grep -q 'after --no-merge — cleaned up ' <<<"$out" && [[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1},${H1}|BASE=${A0}|SPEC=" ]] \
  && [[ "$(jq -r .resolution "$AW/repo/.ticket-loop/stops/20261224-090000-153.json")" == merged-outside-loop ]] || fail "#81: 멈춤 기록과 병합 대기 기록이 함께 있는 티켓: $out"
aw_reset 153; aw_stop_rec 153; echo wip > "$(awt 153)/notes.txt"
out="$(aw_run CLOSED_IN=153)"
grep -qF 'has 1 uncommitted file (notes.txt) — leaving' <<<"$out" && ! grep -q 'after the stop' <<<"$out" && aw_kept 153 && [[ -f "$(awt 153)/notes.txt" && ! -e "$AW/closed" ]] \
  && [[ "$(jq -r .resolved_at "$AW/repo/.ticket-loop/stops/20261224-090000-153.json")" == null && "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1},${H1}|BASE=${A0}|SPEC=" ]] \
  || fail "#81: 남기기로 한 워크트리를 멈춤 기록 쪽이 지움: $out"
# 그런 티켓은 --dry-run 에서도 한 줄만 찍고(멈춤 기록 쪽의 "cleans up" 줄이 따라붙지 않는다), 병합 대기 쪽 조회가 실패하면 멈춤 기록 쪽도 건드리지 않는다
out="$(aw_run CLOSED_IN=153 DRY_RUN=1)"
[[ "$(grep -c 'was merged outside the loop' <<<"$out")" == 1 ]] && grep -qF "a real run leaves the worktree $(awt 153) as it is (1 uncommitted file (notes.txt))" <<<"$out" || fail "#81: 두 기록이 있는 티켓의 --dry-run 이 두 줄을 찍음: $out"
aw_reset 153; aw_stop_rec 153; echo wip > "$(awt 153)/notes.txt"
out="$(aw_run CLOSED_IN=153 FAIL_PR=167)"
grep -qF '#153: could not look up PR #167 (GitHub)' <<<"$out" && ! grep -q 'was merged outside the loop' <<<"$out" && aw_kept 153 && [[ -f "$(awt 153)/notes.txt" ]] \
  && [[ "$(awrec 153 .resolved_at)" == null && "$(jq -r .resolved_at "$AW/repo/.ticket-loop/stops/20261224-090000-153.json")" == null ]] || fail "#81: 병합 대기 쪽 조회가 실패했는데 멈춤 기록 쪽이 그 티켓을 지움: $out"
# 멈춤 기록 쪽이 정리한 티켓의 미해결 병합 대기 기록(다른 PR 의 것 — 병합 없이 닫힘)도 함께 해결을 표시한다
aw_reset 153; aw_stop_rec 153
jq '.pr = 160' "$AWD/20261225-101503-153.json" > "$AW/rec.n" && mv "$AW/rec.n" "$AWD/20261225-101503-153.json"
jq '. + [{number: 160, state: "CLOSED", headRefName: "issue-153", headRefOid: "x", mergeCommit: null, mergedAt: null}]' "$AW/prs.json" > "$AW/prs.n" && mv "$AW/prs.n" "$AW/prs.json"
out="$(aw_run CLOSED_IN=153)"
grep -q '^#153: PR #167 was merged outside the loop after the stop — cleaned up ' <<<"$out" && [[ "$(awrec 153 '[.resolution, .resolved_pr] | join("|")')" == "merged-outside-loop|167" ]] && aw_gone 153 \
  || fail "#81: 멈춤 기록 쪽이 정리한 티켓의 병합 대기 기록: $out / $(awrec 153 -c)"
aw_prs MERGED MERGED
# 기록의 표시(해결·merge_seen_at)는 그 병합을 창에 넣어 저장한 뒤에 적는다 — 그 사이에 루프가 죽어도(Ctrl-C·kill) 기록이 미해결로 남아 다음 훑기가
# 그 병합을 다시 창에 넣는다. 병합 대기 기록·멈춤 기록·남긴 워크트리 모두 같다
CRASH='pm_add() { echo "CRASH in pm_add"; exit 7; }'
aw_reset 153 154; aw_stop_rec 153; rm -f "$AWD/20261225-101503-153.json"; echo wip > "$(awt 154)/notes.txt"
out="$(aw_run CLOSED_IN='153 154' AFTER_SOURCE="$CRASH" || true)"
grep -qxF 'CRASH in pm_add' <<<"$out" && [[ "$(jq -r .resolved_at "$AW/repo/.ticket-loop/stops/20261224-090000-153.json")" == null && "$(awrec 154 '[.resolved_at, .merge_seen_at] | join("|")')" == "|" ]] \
  || fail "#81: 창에 넣기 전에 기록에 표시를 남김(그 사이에 죽으면 그 병합은 검증 없이 넘어간다): $out / $(awrec 154 -c)"
out="$(aw_run CLOSED_IN='153 154')"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=153,167,${M1} 154,168,${M2},${H2}|BASE=${A0}|SPEC=" && "$(jq -r .resolution "$AW/repo/.ticket-loop/stops/20261224-090000-153.json")" == merged-outside-loop ]] \
  && [[ "$(awrec 154 '[.resolved_at, (.merge_seen_at | type)] | join("|")')" == "|string" ]] || fail "#81: 죽은 뒤의 다음 훑기가 그 병합들을 창에 넣지 않음: $out"
echo "ok  훑기 — 병합 둘은 병합된 순서로 창에(멈춤 기록 쪽 포함), 멈춤 기록과 병합 대기 기록이 함께 있는 티켓, 표시는 창 저장 뒤(#81)"

# --dry-run: 정리할 것, 창에 넣을지, 남길 워크트리와 그 이유를 찍기만 한다 — 기록·라벨·창·워크스페이스·워크트리·브랜치를 바꾸지 않는다
aw_reset 153 154; echo wip > "$(awt 154)/notes.txt"
out="$(aw_run CLOSED_IN='153 154' DRY_RUN=1)"
grep -qxF "#153: PR #167 was merged outside the loop after --no-merge — a real run cleans up the cmux workspace, the worktree $(awt 153), local branch issue-153-bot, local branch issue-153, origin/issue-153-bot and queues the merge for the post-merge check" <<<"$out" \
  && grep -qxF "#154: PR #168 was merged outside the loop after --no-merge — a real run leaves the worktree $(awt 154) as it is (1 uncommitted file (notes.txt)) and queues the merge for the post-merge check" <<<"$out" \
  || fail "#81: --dry-run 줄이 다르다: $out"
[[ "$(tail -n 1 <<<"$out")" == "PENDING=|BASE=|SPEC=" && ! -e "$AW/closed" && ! -e "$AW/state.json" && "$(awgh)" == "pr view,issue view,pr view,issue view" ]] && aw_kept 153 && aw_kept 154 \
  && [[ "$(awrec 153 '[.resolved_at, .merge_seen_at] | join("|")')" == "|" && "$(awrec 154 '[.resolved_at, .merge_seen_at] | join("|")')" == "|" ]] || fail "#81: --dry-run 이 무언가를 바꿈: $out / $(awgh)"
out="$(aw_run CLOSED_IN='153 154' DRY_RUN=1 POST_MERGE=0)"
grep -qxF "#153: PR #167 was merged outside the loop after --no-merge — a real run cleans up the cmux workspace, the worktree $(awt 153), local branch issue-153-bot, local branch issue-153, origin/issue-153-bot" <<<"$out" || fail "#81: 검증이 꺼진 --dry-run 줄: $out"
echo "ok  병합 대기 훑기 — --dry-run 은 정리할 것·남길 워크트리를 찍기만 한다(#81)"

# --no-merge 갈래(#81): run_ticket 을 그대로 돌린다(워커·PR·CI 는 가짜). CI 통과 뒤 병합하지 않고 병합 대기 기록 하나를 .git 안에 남긴다 — 이슈·PR·스펙·
# 워크트리·워크트리를 만들 때의 브랜치·백엔드·워크스페이스 id·CI 확인 head, 해결 표시는 null. LOG_FILE=/dev/null 이어도 쓰고(티켓 기록은 그때 안 쓴다),
# 멈춤 기록 디렉터리에는 아무것도 생기지 않고, git status 에 새 미추적 파일이 뜨지 않는다. 못 쓰면 경고 한 줄 뒤 계속한다
{ sed -n '/^# ---------- 병합된 티켓 정리 ----------/,/^# ---------- 메인 ----------/p' "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^record_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh"; } > "$AW/rt.sh"
grep -q '^run_ticket() {' "$AW/rt.sh" && grep -q '^write_awaiting_record() {' "$AW/rt.sh" && grep -q '^record_ticket() {' "$AW/rt.sh" || fail "#81: run_ticket·write_awaiting_record 를 떼어 오지 못함"
nm_run() {   # 환경(VAR=값 …) → run_ticket 12 의 로그 줄들과 마지막에 "RC=…"
  rm -rf "$AWD" "$AW/repo/.ticket-loop"
  (cd "$AW/repo" && env AW="$AW" "$@" bash -c '
    set -euo pipefail
    ROOT="$PWD"; MAIN_WT="$PWD"; OWNER_REPO=o/r; BASE_BRANCH=main; BRANCH_PREFIX=issue-; BACKEND=cmux; BACKEND_NAME=cmux; PARENT="${PARENT:-}"
    AWAIT_DIR="${AWAIT_DIR_IN:-$PWD/.git/ticket-loop-awaiting-merge}"; LOG_FILE=/dev/null; RECORDS_FILE="$PWD/.ticket-loop/tickets.jsonl"
    NO_MERGE=1; POST_MERGE=1; REPAIR_ROUNDS=1; TICKET_TIMEOUT_SEC=60; CI_SKIP_CMD=""; CI_SKIP_REGEX=x; IN_REVIEW_LABEL=in-review; STOPPED_LABEL=loop-stopped
    log() { case "${1:-}" in title|step|ok|warn|err) [[ $# -lt 2 ]] || shift ;; esac; echo "$*"; }
    backend_worktree_create() { WT=ws-12; WT_PATH="$AW/wts/issue-12"; WT_BRANCH=issue-12; HANDLE=surface-12; }
    worker_prompt() { :; }; backend_set_status() { :; }; ensure_agent_started() { :; }; phase() { :; }; detect_model() { :; }; progress_reset() { :; }; progress_sync() { :; }
    wait_stop_reset() { :; }; bg_wait() { "$@"; }; wait_for_pr() { echo 34; }; pr_created_epoch() { date +%s; }; fmt_epoch() { echo "$1"; }; limit_wait_sec() { echo 0; }
    mergeable_state() { echo MERGEABLE; }; ci_expected() { [[ "${CI_EXPECTED:-1}" == 1 ]]; }; ci_passed_at_head() { CI_HEAD="${CI_HEAD_IN:-}"; }; ci_run_sec() { echo 5; }
    spec_of_ticket() { echo "${PARENT:-${SPEC_OF:-0}}"; }; merge_pr() { echo "MERGE CALLED"; }; die() { echo "DIE $*"; exit 1; }
    source "$AW/rt.sh"
    CI_HEAD=stale-head-of-the-ticket-before
    rc=0; run_ticket 12 T12 || rc=$?
    echo "RC=$rc"' 2>&1)
}
nmrec() { cat "$AWD"/*-12.json 2>/dev/null | jq -c "$1"; }
NM_NOTE='Once it is merged and the issue is closed, the loop cleans up after it (before the next ticket, at the end of the run, or when the next run starts).'
before="$(awg status --porcelain)"
out="$(nm_run CI_HEAD_IN="$H1" PARENT=40)"
[[ "$(tail -n 1 <<<"$out")" == "RC=0" ]] && ! grep -q 'MERGE CALLED\|DIE ' <<<"$out" && grep -qxF "#12: --no-merge — merge PR #34 yourself. The worktree is kept (ws-12). ${NM_NOTE}" <<<"$out" \
  || fail "#81: --no-merge 갈래의 로그·종료: $out"
[[ "$(ls "$AWD" | wc -l | tr -d ' ')" == 1 && "$(nmrec '[.repo, .issue, .pr, .spec, .worker_worktree, .worktree_branch, .backend, .workspace, .ci_head, .resolved_at, .resolution, .resolved_pr, (.created_at | test("^20[0-9-]+T[0-9:]+Z$"))]')" \
     == "[\"o/r\",12,34,40,\"$AW/wts/issue-12\",\"issue-12\",\"cmux\",\"ws-12\",\"${H1}\",null,null,null,true]" ]] || fail "#81: 병합 대기 기록의 내용: $(nmrec . 2>&1) / $out"
[[ "$(nmrec .id)" == "\"$(basename "$(ls "$AWD"/*-12.json)" .json)\"" && ! -e "$AW/repo/.ticket-loop" && "$(awg status --porcelain)" == "$before" ]] \
  || fail "#81: 병합 대기 기록이 멈춤 기록 디렉터리·티켓 기록·git status 에 흔적을 남김(LOG_FILE=/dev/null): $(ls -A "$AW/repo/.ticket-loop" 2>/dev/null) / $(awg status --porcelain)"
# --parent 없는 실행은 GitHub 의 부모 이슈를 적고(없으면 null), CI 가 붙지 않는 PR 은 CI 확인 head 가 null 이다(앞 티켓의 값이 실리지 않는다)
out="$(nm_run SPEC_OF=141 CI_HEAD_IN="$H1")"; [[ "$(nmrec '[.spec, .ci_head]')" == "[141,\"${H1}\"]" ]] || fail "#81: 부모 이슈가 있는 티켓의 기록: $(nmrec .)"
out="$(nm_run CI_EXPECTED=0)"
[[ "$(nmrec '[.spec, .ci_head, .pr]')" == "[null,null,34]" ]] && grep -qF 'merging without checks (PR #34)' <<<"$out" || fail "#81: CI 가 붙지 않는 PR 의 기록(스펙 없음): $(nmrec .) / $out"
out="$(nm_run CI_HEAD_IN=)"; [[ "$(nmrec .ci_head)" == null ]] || fail "#81: CI 확인 head 가 없는 실행의 기록: $(nmrec .)"
# 기록을 쓰지 못하면(디렉터리를 만들 수 없음) 경고 한 줄을 남기고 루프는 계속한다 — 정리 안내는 붙이지 않는다
: > "$AW/not-a-dir"
out="$(nm_run AWAIT_DIR_IN="$AW/not-a-dir/x")"
[[ "$(tail -n 1 <<<"$out")" == "RC=0" ]] && grep -qxF "#12: could not write the awaiting-merge record ($AW/not-a-dir/x) — the loop will not clean up after PR #34 is merged. Clean up by hand then: bash scripts/ticket-state.sh 12" <<<"$out" \
  && grep -qxF '#12: --no-merge — merge PR #34 yourself. The worktree is kept (ws-12).' <<<"$out" || fail "#81: 병합 대기 기록을 쓰지 못할 때: $out"
echo "ok  --no-merge 갈래 — 병합 대기 기록(.git 안, LOG_FILE=/dev/null 에서도, 멈춤 기록·git status 흔적 없음), 못 쓰면 경고 뒤 계속(#81)"

# #81 을 스크립트째로: 병합 대기 기록의 티켓이 루프 밖에서 병합된 저장소에서 대상 0건으로 돌린다(가짜 gh·tmux, 진짜 git). --dry-run 은 찍기만 하고,
# 실제 실행은 워크트리·브랜치를 지우고 그 병합을 CI 확인 head 와 함께 창에 넣어 끝 검증이 본다 — 기본 브랜치 끝의 트리가 그 head 의 트리와 같으면
# 건너뛰고(POST_MERGE_SKIP_SAME_TREE=1, #73), 다르면(그 뒤에 다른 병합이 있음) 검증이 돈다. bash 3.2 로도 돌린다
NS="$(cd "$T" && pwd -P)/no-merge-script"; mkdir -p "$NS/bin" "$NS/home"
cat > "$NS/bin/gh" <<'GH'
#!/bin/bash
case "$1 $2" in
  "repo view") case "$*" in *nameWithOwner*) echo o/r ;; *defaultBranchRef*) echo main ;; *) echo https://example.test/o/r ;; esac ;;
  "issue list") echo '[]' ;;
  "issue view") case "$*" in *title*) echo "T$3" ;; *) echo CLOSED ;; esac ;;
  "pr view") cat "$NS/pr.json" ;;
  "issue edit") echo "edit $3 $5" >> "$NS/edits" ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
GH
printf '#!/bin/bash\nexit 0\n' > "$NS/bin/tmux"; printf '#!/bin/bash\nexit 0\n' > "$NS/bin/osascript"; chmod +x "$NS/bin/"*
ns_run() { (cd "$NS/repo" && HOME="$NS/home" XDG_CONFIG_HOME="$NS/home/.config" PATH="$NS/bin:$PATH" NS="$NS" BACKEND=tmux AGENT=codex WORKTREE_DIR="$NS/wts" \
  POST_MERGE_CMD='echo checked-at "$(git rev-parse HEAD)"' POST_MERGE_RETRY_CMD= POST_MERGE_SKIP_SAME_TREE=1 SLACK_WEBHOOK_URL= LOOP_TRIAGE=0 REPORT_OPEN=0 "$@" 2>&1); }
nsg() { git -C "$NS/repo" -c user.name=t -c user.email=t@t "$@"; }
for shell in "${shells[@]}"; do
  for later in 0 1; do   # 1: #153 의 병합 뒤에 다른 병합이 하나 더 있다(끝의 트리가 CI 확인 head 의 트리와 다르다)
    rm -rf "$NS/repo" "$NS/origin.git" "$NS/wts" "$NS/home/.cache" "$NS/edits"
    git -C "$NS" init -q --bare origin.git; git clone -q "$NS/origin.git" "$NS/repo" 2>/dev/null
    nsg commit -q --allow-empty -m init; NS0="$(nsg rev-parse HEAD)"; nsg push -q origin HEAD:main 2>/dev/null; nsg fetch -q origin
    mkdir -p "$NS/repo/scripts"; cp "$KIT/files/scripts/ticket-loop.sh" "$NS/repo/scripts/"
    nsg worktree add -q -b issue-153 "$NS/wts/issue-153" origin/main; git -C "$NS/wts/issue-153" checkout -q -b issue-153-bot
    echo feature > "$NS/wts/issue-153/feature.txt"; git -C "$NS/wts/issue-153" add feature.txt; git -C "$NS/wts/issue-153" -c user.name=t -c user.email=t@t commit -q -m 'work #153'
    NSH="$(git -C "$NS/wts/issue-153" rev-parse HEAD)"; git -C "$NS/wts/issue-153" push -q origin issue-153-bot 2>/dev/null
    # 사람이 GitHub 에서 병합했다 — 기본 브랜치는 origin 에서만 움직인다(메인 체크아웃은 그대로)
    git clone -q "$NS/origin.git" "$NS/merger" 2>/dev/null; git -C "$NS/merger" checkout -q -B main origin/main
    git -C "$NS/merger" -c user.name=t -c user.email=t@t merge -q --no-ff -m 'merge #153' origin/issue-153-bot; NSM="$(git -C "$NS/merger" rev-parse HEAD)"
    [[ $later -eq 0 ]] || { echo other > "$NS/merger/other.txt"; git -C "$NS/merger" add other.txt; git -C "$NS/merger" -c user.name=t -c user.email=t@t commit -q -m 'merge #200 (someone else)'; }
    NSTIP="$(git -C "$NS/merger" rev-parse HEAD)"; git -C "$NS/merger" push -q origin HEAD:main 2>/dev/null; rm -rf "$NS/merger"
    mkdir -p "$NS/repo/.git/ticket-loop-awaiting-merge"; NSREC="$NS/repo/.git/ticket-loop-awaiting-merge/20261225-101500-153.json"
    jq -n --arg wt "$NS/wts/issue-153" --arg ci "$NSH" '{id: "20261225-101500-153", created_at: "2026-12-25T01:15:00Z", repo: "o/r", issue: 153, pr: 167, spec: null, worker_worktree: $wt,
      worktree_branch: "issue-153", backend: "tmux", workspace: "@7", ci_head: $ci, resolved_at: null, resolution: null, resolved_pr: null}' > "$NSREC"
    jq -n --arg h "$NSH" --arg m "$NSM" '{number: 167, state: "MERGED", headRefName: "issue-153-bot", headRefOid: $h, mergeCommit: {oid: $m}, mergedAt: "2026-12-25T02:00:00Z"}' > "$NS/pr.json"
    left="the worktree $NS/wts/issue-153, local branch issue-153-bot, local branch issue-153, origin/issue-153-bot"
    rc=0; out="$(ns_run "$shell" scripts/ticket-loop.sh --dry-run)" || rc=$?
    [[ $rc -eq 0 ]] && grep -qF "#153: PR #167 was merged outside the loop after --no-merge — a real run cleans up ${left} and queues the merge for the post-merge check" <<<"$out" \
      && [[ -d "$NS/wts/issue-153" && ! -e "$NS/edits" && "$(jq -r .resolved_at "$NSREC")" == null && ! -e "$NS/repo/.git/ticket-loop-post-merge.json" && ! -d "$NS/repo/.ticket-loop/stops" ]] \
      || fail "#81 스크립트째 --dry-run($shell, later=$later, rc=$rc): $out"
    rc=0; out="$(ns_run "$shell" scripts/ticket-loop.sh)" || rc=$?
    pmlog="$(ls "$NS/repo/.ticket-loop/"post-merge-153*.log 2>/dev/null | head -n 1 || true)"
    [[ $rc -eq 0 ]] && ! grep -q 'syntax error\|unbound variable\|ERROR' <<<"$out" \
      && grep -qF "#153: PR #167 was merged outside the loop after --no-merge — cleaned up ${left}; queued for the post-merge check" <<<"$out" \
      && grep -q 'post-merge check: 1 merged ticket from an earlier run not checked yet (#153)' <<<"$out" && grep -q 'No tickets to process\.' <<<"$out" \
      || fail "#81 스크립트째 실행($shell, later=$later, rc=$rc): $out"
    if [[ $later -eq 0 ]]; then
      grep -qF "post-merge check at the end of the run: skipped — tree identical to CI-verified head ${NSH:0:7} of PR #167" <<<"$out" && [[ -z "$pmlog" ]] \
        || fail "#81: 같은 트리인데 끝 검증을 건너뛰지 않음($shell): $out"
    else
      grep -qF "of CI-verified head ${NSH:0:7} of PR #167 (POST_MERGE_SKIP_SAME_TREE=1)" <<<"$out" && grep -q 'post-merge check at the end of the run: passed' <<<"$out" \
        && [[ -n "$pmlog" ]] && grep -qF "checked-at $NSTIP" "$pmlog" || fail "#81: 트리가 다른데 끝 검증이 돌지 않음($shell): $out / $(cat "$pmlog" 2>/dev/null)"
    fi
    [[ ! -e "$NS/wts/issue-153" && -z "$(nsg branch --list issue-153 issue-153-bot)" && -z "$(nsg ls-remote --heads origin issue-153-bot)" ]] || fail "#81: 스크립트째 실행 뒤 워크트리·브랜치가 남음($shell, later=$later)"
    [[ "$(jq -r '[.resolution, .resolved_pr] | join("|")' "$NSREC")" == "merged-outside-loop|167" && "$(sort "$NS/edits" | paste -sd , -)" == "edit 153 in-review,edit 153 loop-stopped" \
       && "$(jq -c '.pending' "$NS/repo/.git/ticket-loop-post-merge.json")" == "[]" && ! -d "$NS/repo/.ticket-loop/stops" ]] && ! nsg status --porcelain | grep -q awaiting \
      || fail "#81: 스크립트째 실행 뒤 기록·라벨·창($shell, later=$later): $(cat "$NSREC") / $(cat "$NS/edits" 2>/dev/null) / $(cat "$NS/repo/.git/ticket-loop-post-merge.json" 2>/dev/null)"
    # 다시 돌리면 그 기록을 다시 처리하지 않는다
    out="$(ns_run "$shell" scripts/ticket-loop.sh)" || fail "#81: 두 번째 실행 실패($shell): $out"
    ! grep -q 'merged outside the loop' <<<"$out" || fail "#81: 해결된 병합 대기 기록을 두 번째 실행이 다시 처리함($shell): $out"
  done
done
echo "ok  병합 대기 티켓의 루프 밖 병합 — 스크립트째 --dry-run·정리·끝 검증(같은 트리면 건너뜀, 다르면 돎)·해결 표시(#81, ${shells[*]})"

# #68: ticket-state.sh — 워커 세션 칸(워크트리 디렉터리가 지워져도 경로로 찾는다), 루프 잠금 칸은 루프 본체만, 병합됐는데 남은 것이 있으면 정리 명령
TS="$(cd "$T" && pwd -P)/tstate"; mkdir -p "$TS/bin" "$TS/home"
git -C "$TS" init -q --bare origin.git
git clone -q "$TS/origin.git" "$TS/repo" 2>/dev/null
git -C "$TS/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; git -C "$TS/repo" push -q origin HEAD:main 2>/dev/null
mkdir -p "$TS/repo/scripts" "$TS/repo/.ticket-loop/stops"; cp "$KIT/files/scripts/ticket-state.sh" "$TS/repo/scripts/"
printf 'BACKEND="${BACKEND:-cmux}"\nWORKTREE_DIR="${WORKTREE_DIR:-%s}"\n' "$TS/wts" > "$TS/repo/.ticket-loop/loop.env"
cat > "$TS/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "repo view") echo o/r ;;
  "issue view") echo "CLOSED | 라벨:  | 담당: " ;;
  "pr list") cat "$TS/prs.json" ;;
  *) exit 0 ;;
esac
GH
cat > "$TS/bin/cmux" <<'CMUX'
#!/usr/bin/env bash
[[ "$1 ${2:-}" == "workspace list" ]] && jq -c '{workspaces: .}' "$TS/ws.json"
CMUX
# lsof·ps 는 고정 자료를 낸다 — 71672 는 지워진 워크트리를 cwd 로 둔 워커(프롬프트에 ticket-loop.sh 글자), 500 은 루프 본체, 600 은 다른 티켓(issue-1530)의 워커
cat > "$TS/bin/lsof" <<'LSOF'
#!/usr/bin/env bash
printf 'p71672\nfcwd\nn%s\np600\nfcwd\nn%s\np500\nfcwd\nn%s\n' "$TS/wts/issue-153" "$TS/wts/issue-1530" "$TS/repo"
LSOF
cat > "$TS/bin/ps" <<'PS'
#!/usr/bin/env bash
all="71672 /Users/a/.local/bin/claude --session-id x /implement 153 — 무인 루프(ticket-loop.sh)에서 실행 중이다.
  600 claude /implement 1530 — 무인 루프(ticket-loop.sh)에서 실행 중이다.
  500 bash scripts/ticket-loop.sh --parent 141
  501 /bin/bash -x ./scripts/ticket-loop.sh 153
  700 vim scripts/ticket-loop.sh
  701 bash -c echo ticket-loop.sh"
[[ -n "${LOOP_RUNNING:-}" ]] || all="$(grep -v '^ *50[01] ' <<<"$all")"
if [[ " $* " == *" -p "* ]]; then grep -E "^ *${*: -1} " <<<"$all"; else printf '%s\n' "$all"; fi
PS
chmod +x "$TS/bin/"*
tstate() { (cd "$TS/repo" && env PATH="$TS/bin:$PATH" TS="$TS" HOME="$TS/home" XDG_CONFIG_HOME="$TS/home/.config" "$@" bash scripts/ticket-state.sh 153 2>&1); }
echo '[{"number":167,"state":"MERGED","headRefName":"issue-153-bot"},{"number":160,"state":"CLOSED","headRefName":"issue-153"},{"number":9,"state":"MERGED","headRefName":"issue-1530"}]' > "$TS/prs.json"
jq -n --arg p "$TS/wts/issue-153" '[{id: "WS-1", custom_title: "issue-153", current_directory: $p}, {id: "WS-2", custom_title: "issue-153", current_directory: "/other/issue-153"},
  {id: "WS-3", custom_title: "issue-1530", current_directory: ($p + "0")}, {id: "WS-4", custom_title: "PDMate", current_directory: null}]' > "$TS/ws.json"
git -C "$TS/repo" branch -q issue-153; git -C "$TS/repo" branch -q issue-153-bot; git -C "$TS/repo" push -q origin issue-153-bot 2>/dev/null
# 실측 꼴(pdmate #153): 워크트리는 손으로 지웠고 cmux 워크스페이스와 워커 프로세스가 남았다. 루프는 돌지 않는다
out="$(tstate)"
sect() { awk -v h="== $1" '$0 == h || index($0, h " ") == 1 { on = 1; next } /^== / { on = 0 } on' <<<"$out"; }
[[ "$(sect '워크트리')" == "(없음)" ]] || fail "#68: 워크트리 칸: $out"
[[ "$(sect '워커 세션')" == "cmux 워크스페이스 WS-1 \"issue-153\" $TS/wts/issue-153"$'\n'"cmux 워크스페이스 WS-2 \"issue-153\" /other/issue-153  (이름만 같다 — 다른 저장소의 것일 수 있다)"$'\n'"71672 /Users/a/.local/bin/claude --session-id x /implement 153 — 무인 루프(ticket-loop.sh)에서 실행 중이다." ]] \
  || fail "#68: 워커 세션 칸(지워진 워크트리의 워크스페이스·프로세스, issue-1530 은 아니다): $(sect '워커 세션')"
[[ "$(sect '루프 잠금')" == "(없음)" ]] || fail "#68: 루프가 돌지 않는데 루프 잠금 칸에 무언가 찍힘(워커 프로세스?): $(sect '루프 잠금')"
[[ "$(sect '정리')" == "(루프가 병합 뒤에 하는 순서다. 이 티켓의 멈춤 기록이나 병합 대기 기록이 있으면 루프의 다음 훑기가 스스로 정리한다)
  cmux workspace close WS-1 --force
  cmux workspace close WS-2 --force   # \"issue-153\" — 이름만 같다. 이 저장소의 것인지 먼저 확인
  git branch -D issue-153-bot
  git branch -D issue-153
  git push origin --delete issue-153-bot" ]] && grep -qxF '== 정리 — #167 병합됨, 남은 것이 있다' <<<"$out" || fail "#68: 정리 명령(워크스페이스 → 브랜치 → 원격): $out"
# 루프 본체가 돌면 그것만 찍힌다(bash 가 ticket-loop.sh 를 실행 — 옵션이 끼어도). vim·bash -c 의 글자는 아니다
out="$(tstate LOOP_RUNNING=1)"
[[ "$(sect '루프 잠금')" == "(없음)"$'\n'"500 bash scripts/ticket-loop.sh --parent 141"$'\n'"501 /bin/bash -x ./scripts/ticket-loop.sh 153" ]] || fail "#68: 루프 잠금 칸이 루프 본체만 찍지 않음: $(sect '루프 잠금')"
# 워크트리가 남아 있으면 워크스페이스 다음에 워크트리를 지우는 명령이 온다(멈춤 기록의 경로도 본다). tmux·Orca 는 각자의 명령
git -C "$TS/repo" worktree add -q "$TS/elsewhere/issue-153" issue-153
jq -n --arg wt "$TS/elsewhere/issue-153" '{issue: 153, worker_worktree: $wt}' > "$TS/repo/.ticket-loop/stops/a.json"
out="$(tstate)"
[[ "$(sect '정리' | sed -n '2,5p')" == "  cmux workspace close WS-1 --force
  cmux workspace close WS-2 --force   # \"issue-153\" — 이름만 같다. 이 저장소의 것인지 먼저 확인
  git worktree remove --force $TS/elsewhere/issue-153
  git worktree prune" ]] || fail "#68: 워크트리가 남은 정리 명령: $out"
out="$(tstate BACKEND=orca)"
[[ "$(sect '정리' | sed -n '2,3p')" == "  orca worktree rm --worktree path:$TS/elsewhere/issue-153 --force
  git worktree prune" && "$(sect '워커 세션')" == "71672 "* ]] || fail "#68: Orca 의 정리 명령: $out"
git -C "$TS/repo" worktree remove --force "$TS/elsewhere/issue-153"; rm -f "$TS/repo/.ticket-loop/stops/a.json"
# 남은 것이 없으면 정리 칸을 찍지 않는다. 병합되지 않았으면(열린 PR) 남은 것이 있어도 찍지 않는다
echo '[{"number":167,"state":"OPEN","headRefName":"issue-153-bot"}]' > "$TS/prs.json"
out="$(tstate)"; ! grep -q '^== 정리' <<<"$out" && grep -q '^cmux 워크스페이스 WS-1 ' <<<"$out" || fail "#68: 열린 PR 인데 정리 명령을 찍음: $out"
echo '[{"number":167,"state":"MERGED","headRefName":"issue-153-bot"}]' > "$TS/prs.json"; echo '[]' > "$TS/ws.json"
git -C "$TS/repo" branch -q -D issue-153 issue-153-bot; git -C "$TS/repo" push -q origin --delete issue-153-bot 2>/dev/null
printf '#!/usr/bin/env bash\nexit 0\n' > "$TS/bin/lsof"
out="$(tstate)"; ! grep -q '^== 정리' <<<"$out" && [[ "$(sect '워커 세션')" == "(없음)" ]] || fail "#68: 남은 것이 없는데 정리 칸을 찍음: $out"
! grep -v '^ *#' "$KIT/files/scripts/ticket-state.sh" | grep -q 'pgrep' || fail "#68: ticket-state.sh 가 아직 pgrep -fl ticket-loop 로 루프를 찾는다"
echo "ok  ticket-state.sh 워커 세션·루프 잠금·정리 명령(#68)"

# #81: ticket-state.sh — 미해결 병합 대기 기록이 있는 티켓은 그렇게 보인다(--no-merge 로 남긴 티켓, 기록의 PR 과 그 상태). 기록의 워크트리 경로로도 워커 세션을
# 찾고, 훑기가 남길 워크트리면 그 이유를 한 줄로 보인다
TA="$(cd "$T" && pwd -P)/tstate-awaiting"; mkdir -p "$TA/bin" "$TA/home"
git -C "$TA" init -q --bare origin.git
git clone -q "$TA/origin.git" "$TA/repo" 2>/dev/null
tag() { git -C "$TA/repo" -c user.name=t -c user.email=t@t "$@"; }
tag commit -q --allow-empty -m init; tag push -q origin HEAD:main 2>/dev/null; tag fetch -q origin
mkdir -p "$TA/repo/scripts" "$TA/repo/.ticket-loop" "$TA/repo/.git/ticket-loop-awaiting-merge"; cp "$KIT/files/scripts/ticket-state.sh" "$TA/repo/scripts/"
printf 'BACKEND="${BACKEND:-cmux}"\nWORKTREE_DIR="${WORKTREE_DIR:-%s}"\n' "$TA/wts" > "$TA/repo/.ticket-loop/loop.env"
cat > "$TA/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "repo view") echo o/r ;;
  "issue view") echo "${ISSUE_STATE:-CLOSED} | 라벨:  | 담당: " ;;
  "pr list") jq -c '[.[] | {number, state, headRefName}]' "$TA/prs.json" ;;
  "pr view") [[ -z "${FAIL_PR:-}" ]] || exit 1; jq -ce --argjson n "$3" '.[] | select(.number == $n)' "$TA/prs.json" ;;
  *) exit 0 ;;
esac
GH
printf '#!/usr/bin/env bash\n[[ "$1 ${2:-}" == "workspace list" ]] && jq -c "{workspaces: .}" "$TA/ws.json"\n' > "$TA/bin/cmux"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TA/bin/lsof"; printf '#!/usr/bin/env bash\nexit 0\n' > "$TA/bin/ps"; chmod +x "$TA/bin/"*
tastate() { (cd "$TA/repo" && env PATH="$TA/bin:$PATH" TA="$TA" HOME="$TA/home" XDG_CONFIG_HOME="$TA/home/.config" "$@" bash scripts/ticket-state.sh 153 2>&1); }
tasect() { awk -v h="== $1" '$0 == h || index($0, h " ") == 1 { on = 1; next } /^== / { on = 0 } on' <<<"$out"; }
# 워크트리는 루프가 만드는 자리가 아닌 곳(기록에만 적힌 경로)에 있다 — 워커가 만든 브랜치 issue-153-bot 은 올렸고 HEAD 는 PR head 다
TAW="$TA/elsewhere/wt-153"; tag worktree add -q -b issue-153 "$TAW" origin/main; git -C "$TAW" checkout -q -b issue-153-bot
git -C "$TAW" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'work #153'; TAH="$(git -C "$TAW" rev-parse HEAD)"; git -C "$TAW" push -q origin issue-153-bot 2>/dev/null
jq -n --arg p "$TAW" '[{id: "WS-1", custom_title: "wt", current_directory: $p}]' > "$TA/ws.json"
TAREC="$TA/repo/.git/ticket-loop-awaiting-merge/20261225-101500-153.json"
jq -n --arg wt "$TAW" --arg ci "$TAH" '{id: "20261225-101500-153", created_at: "2026-12-25T01:15:00Z", repo: "o/r", issue: 153, pr: 167, spec: null, worker_worktree: $wt,
  worktree_branch: "issue-153", backend: "cmux", workspace: "WS-1", ci_head: $ci, resolved_at: null, resolution: null, resolved_pr: null}' > "$TAREC"
taprs() { jq -n --arg s "$1" --arg h "$TAH" '[{number: 167, state: $s, headRefName: "issue-153-bot", headRefOid: $h}]' > "$TA/prs.json"; }
# PR 이 열려 있다: 병합 대기 칸에 그렇게, 워커 세션은 기록의 경로로 찾고, 정리 칸은 없다
taprs OPEN; out="$(tastate ISSUE_STATE=OPEN)"
[[ "$(tasect '병합 대기')" == "--no-merge 로 PR 만 연 티켓(기록 20261225-101500-153) — PR #167 열림. 병합하고 이슈가 닫히면 루프의 다음 훑기가 정리한다" ]] || fail "#81: ticket-state 병합 대기 칸(열린 PR): $out"
[[ "$(tasect '워커 세션')" == "cmux 워크스페이스 WS-1 \"wt\" $TAW" ]] && ! grep -q '^== 정리' <<<"$out" || fail "#81: ticket-state 가 기록의 워크트리 경로로 워커 세션을 찾지 못하거나 열린 PR 에 정리 칸을 찍음: $out"
# 병합됐고 이슈가 닫혔다: 병합됨 + 남은 것은 지금의 칸들·정리 칸이 보인다(안내 문구는 훑기)
taprs MERGED; out="$(tastate)"
[[ "$(tasect '병합 대기')" == "--no-merge 로 PR 만 연 티켓(기록 20261225-101500-153) — PR #167 병합됨. 남은 것은 루프의 다음 훑기가 정리한다(시작할 때·티켓 사이·실행 끝)" ]] || fail "#81: ticket-state 병합 대기 칸(병합됨): $out"
[[ "$(tasect '정리' | sed -n '1,3p')" == "(루프가 병합 뒤에 하는 순서다. 이 티켓의 멈춤 기록이나 병합 대기 기록이 있으면 루프의 다음 훑기가 스스로 정리한다)
  cmux workspace close WS-1 --force
  git worktree remove --force $TAW" ]] || fail "#81: ticket-state 정리 칸(안내 문구·기록의 워크트리): $out"
# 훑기가 남길 워크트리면 이유를 한 줄로: 커밋 안 된 변경, PR head 에 없는 커밋
TA_HOW='워크트리가 PR head 그대로 깨끗해지거나(그 작업을 stash 하거나 다른 브랜치로 올리거나 버린다 — 여기에 커밋만 해 두면 계속 남긴다) 워크트리를 직접 지우면 다음 훑기가 정리한다'
echo wip > "$TAW/notes.txt"; out="$(tastate)"
[[ "$(tasect '병합 대기' | sed -n 2p)" == "워크트리 $TAW — 훑기가 지우지 않고 남긴다: 커밋 안 된 변경 1개 (notes.txt). ${TA_HOW}" ]] || fail "#81: ticket-state 남길 워크트리(커밋 안 된 변경): $out"
rm -f "$TAW/notes.txt"; git -C "$TAW" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'local only'; out="$(tastate)"
[[ "$(tasect '병합 대기' | sed -n 2p)" == "워크트리 $TAW — 훑기가 지우지 않고 남긴다: PR #167 의 head 에 없는 커밋 1개. ${TA_HOW}" ]] || fail "#81: ticket-state 남길 워크트리(올리지 않은 커밋): $out"
git -C "$TAW" reset -q --hard "$TAH"; out="$(tastate)"; [[ "$(tasect '병합 대기' | wc -l | tr -d ' ')" == 1 ]] || fail "#81: 깨끗한 워크트리에 남길 이유를 찍음: $out"
# 병합됐는데 이슈가 열려 있음 / 병합 없이 닫힘 / PR 조회 실패
out="$(tastate ISSUE_STATE=OPEN)"; [[ "$(tasect '병합 대기')" == *"— PR #167 병합됨, 이슈는 아직 열려 있다. 이슈가 닫혀야 훑기가 정리한다" ]] || fail "#81: ticket-state 병합 대기 칸(병합됐는데 열린 이슈): $out"
taprs CLOSED; out="$(tastate)"; [[ "$(tasect '병합 대기')" == *"— PR #167 병합 없이 닫힘. 훑기는 이 티켓을 건드리지 않는다" ]] || fail "#81: ticket-state 병합 대기 칸(병합 없이 닫힘): $out"
out="$(tastate FAIL_PR=1)"; [[ "$(tasect '병합 대기')" == *"— PR #167 (상태를 읽지 못함)" ]] || fail "#81: ticket-state 병합 대기 칸(조회 실패): $out"
# 해결된 기록이면(또는 기록이 없으면) 병합 대기 칸이 없다
taprs MERGED; jq '.resolved_at = "2026-12-25T03:00:00Z" | .resolution = "merged-outside-loop"' "$TAREC" > "$TA/rec.n" && mv "$TA/rec.n" "$TAREC"
out="$(tastate)"; ! grep -q '^== 병합 대기' <<<"$out" || fail "#81: 해결된 기록에 병합 대기 칸을 찍음: $out"
echo "ok  ticket-state.sh 병합 대기 칸·기록의 워크트리 경로·남길 워크트리의 이유·정리 안내(#81)"

# 알림·멈춤 보고: 가짜 gh·curl·osascript 로 블록을 그대로 부른다(GitHub·Slack·데스크톱 없이).
#   멈춤은 어떻게 끝나든 한 번 — die·set -e·HUP·INT·TERM·PIPE(정상 종료는 없음), 종료 코드는 그대로, 잠금은 이 실행이 잡았을 때만 푼다
#   Slack: 아이콘·이스케이프(&<>)·#N 링크·멘션은 stop 만(Ctrl-C 는 없음)·로그 꼬리(워커 화면 포함), 웹훅이 없거나 잠금을 안 잡은 실행은 안 보낸다
#   GitHub 기록: 라벨 만들기·코멘트(사유·머신·PR·모델·워크트리 ~·로그는 루프 자신의 줄만)·라벨 붙이기
M="$(cd "$T" && pwd -P)/stop"; mkdir -p "$M/bin"
sed -n '/^# ----- 알림 · 멈춤 보고 -----/,/^# ----- 알림 · 멈춤 보고 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh" > "$M/fn.sh"
grep -q '^stop_report() ' "$M/fn.sh" && grep -q '^on_signal() ' "$M/fn.sh" && grep -q '^on_exit() ' "$M/fn.sh" || fail "알림·멈춤 보고 블록을 찾지 못함"
for b in gh curl osascript; do   # 인자를 \x1e 로 이어 JSON 한 줄로 남긴다(본문의 줄바꿈·따옴표도 그대로)
  printf '#!/usr/bin/env bash\nprintf "%%s\\x1e" "$@" | jq -Rsc --arg cmd %s '"'"'{cmd: $cmd, args: (split("\\u001e")[:-1])}'"'"' >> "$CALLS"\n' "$b" > "$M/bin/$b"
  chmod +x "$M/bin/$b"
done
cat > "$M/run.sh" <<'EOF'
set -euo pipefail
ROOT="$PWD"; OWNER_REPO=o/r; BACKEND=orca; BACKEND_NAME=Orca; AGENT=claude
SLACK_WEBHOOK_URL=https://hooks.example/x; SLACK_MENTION="<@U1>"; STOPPED_LABEL=loop-stopped
LOG_FILE="$PWD/loop.log"; LOCK_DIR="$PWD/lock"
log() { case "$1" in title|step|ok|warn|err) shift ;; esac; printf '[2026-10-15 10:02:00] %s\n' "$*" >> "$LOG_FILE"; }
record_ticket() { printf '%s|%s\n' "$1" "$2" >> rec; }
source fn.sh
REPO_URL=https://github.com/o/r
trap on_exit EXIT; trap 'on_signal HUP' HUP; trap 'on_signal INT' INT; trap 'on_signal TERM' TERM; trap 'on_signal PIPE' PIPE
mkdir "$LOCK_DIR"; LOCK_HELD=1
CUR_N=12; STOP_ISSUE=12; CUR_PR=34; CUR_STARTED=$(( $(date +%s) - 125 )); CUR_MODEL="Opus 5.5"; WT_PATH="$HOME/wt/issue-12"; mkdir -p "$WT_PATH"
eval "${2:-}"
case "$1" in
  die) die '#12: PR #34 CI failed — "x" <y> & z' ;;
  errexit) git -C /nonexistent fetch -q origin main 2>/dev/null ;;
  HUP|INT|TERM|PIPE) kill -"$1" $$; sleep 5 ;;
  bgwait) bg_wait sleep 31.7 ;;   # 루프 pid에만 오는 신호를 밖에서 보낸다
  bgcodes) f() { false; echo after-false; }; out="$(bg_wait f)"; rc3=0; bg_wait sh -c 'exit 3' || rc3=$?; echo "$out|$rc3" > bgcodes ;;
  ok) : ;;
esac
EOF
stop_case() {  # $1 어떻게 끝나나(die|errexit|HUP|INT|TERM|ok), $2 덧붙일 설정(bash 문장) → 종료 코드
  rm -rf "$M/calls.jsonl" "$M/rec" "$M/lock" "$M/.ticket-loop"; : > "$M/calls.jsonl"
  printf '[2026-10-15 09:00:00] ERROR: previous-run-line\n' > "$M/loop.log"   # 같은 날 앞 실행 — 이 실행의 보고에 실리면 안 된다
  local start; start=$(( $(wc -c < "$M/loop.log") ))
  printf '[2026-10-15 10:00:00] #12: PR #34 opened\n  worker-screen-line\n' >> "$M/loop.log"
  local rc=0
  (cd "$M" && PATH="$M/bin:$PATH" CALLS="$M/calls.jsonl" HOME="$M/home" LOG_START_BYTES="$start" bash run.sh "$1" "${2:-}" 2>/dev/null) || rc=$?
  echo "$rc"
}
calls() { jq -s --arg c "$1" '[.[] | select(.cmd == $c)] | length' "$M/calls.jsonl"; }
slack_text() { jq -rs '[.[] | select(.cmd == "curl")][0].args as $a | $a[($a | index("--data")) + 1] | fromjson | .text' "$M/calls.jsonl"; }
gh_comment() { jq -rs '[.[] | select(.cmd == "gh" and .args[1] == "comment")][0].args as $a | ($a[2] + "\n" + $a[($a | index("--body")) + 1])' "$M/calls.jsonl"; }
L='<https://github.com/o/r/issues'
rc="$(stop_case die)"; [[ "$rc" == 1 ]] || fail "die 종료 코드: $rc"
[[ "$(cat "$M/rec")" == 'stopped|#12: PR #34 CI failed — "x" <y> & z' ]] || fail "die: 티켓 기록: $(cat "$M/rec")"
[[ "$(calls curl)" == 1 && "$(calls osascript)" == 1 ]] || fail "die: Slack·데스크톱 알림이 한 번씩이 아님(curl $(calls curl), osascript $(calls osascript))"
out="$(slack_text)"
[[ "$out" == ":octagonal_sign: *Ticket loop stopped* · o/r · "* ]] || fail "die: Slack 머리줄: $out"
grep -qF "<@U1> $L/12|#12>: PR $L/34|#34> CI failed — \"x\" &lt;y&gt; &amp; z" <<<"$out" || fail "die: Slack 본문(멘션·링크·이스케이프): $out"
grep -qF '```' <<<"$out" && grep -qF 'worker-screen-line' <<<"$out" && grep -qF 'ERROR: #12: PR #34' <<<"$out" || fail "die: Slack 에 로그 꼬리(워커 화면·ERROR 줄)가 없음: $out"
[[ "$(jq -rs '[.[] | select(.cmd == "osascript")][0].args[-2:] | join("|")' "$M/calls.jsonl")" == 'Ticket loop stopped|#12: PR #34 CI failed — "x" <y> & z' ]] || fail "die: 데스크톱 알림 문구가 인자로 가지 않음"
[[ "$(jq -rs '[.[] | select(.cmd == "gh") | .args[0:2] | join(" ")] | join(",")' "$M/calls.jsonl")" == "label create,issue comment,issue edit" ]] || fail "die: gh 호출 순서: $(jq -c . "$M/calls.jsonl")"
jq -e -s '[.[] | select(.cmd == "gh" and .args[1] == "edit")][0].args | . == ["issue","edit","12","--add-label","loop-stopped"]' "$M/calls.jsonl" >/dev/null || fail "die: 라벨 붙이기 인자"
out="$(gh_comment)"
for want in $'12\n**ticket-loop 중단** — #12: PR #34 CI failed' '에이전트 claude (Opus 5.5)' '(2분)' '- PR #34' '워크트리 `~/wt/issue-12` — 조사용' '루프 로그 `loop.log`' '<details><summary>루프 로그 마지막 2줄</summary>' 'ERROR: #12: PR #34 CI failed'; do
  grep -qF -- "$want" <<<"$out" || fail "die: GitHub 코멘트에 '$want' 없음: $out"
done
! grep -q 'worker-screen-line' <<<"$out" || fail "die: GitHub 코멘트에 워커 화면 줄이 실림(루프 자신의 줄만이어야 한다)"
! grep -q 'previous-run-line' <<<"$out" && ! grep -q 'previous-run-line' <<<"$(slack_text)" || fail "die: 같은 날 앞 실행의 로그 줄이 GitHub·Slack 보고에 섞임"
[[ ! -e "$M/lock" ]] || fail "die: 잡은 잠금을 풀지 않음"
rc="$(stop_case errexit)"; [[ "$rc" == 128 ]] || fail "set -e 종료 코드가 걸린 명령의 것이 아님: $rc"
[[ "$(cat "$M/rec")" == 'stopped|#12: unexpected exit (status 128) at: git -C /nonexistent fetch -q origin main 2> /dev/null' ]] || fail "set -e: 사유: $(cat "$M/rec")"
[[ "$(calls curl)" == 1 ]] && grep -qF "<@U1> $L/12|#12>: unexpected exit (status 128)" <<<"$(slack_text)" || fail "set -e: Slack: $(slack_text)"
[[ ! -e "$M/lock" ]] || fail "set -e: 잠금을 풀지 않음"
for sig in HUP INT TERM PIPE; do
  rc="$(stop_case "$sig")"
  case "$sig" in HUP) want=129; why="terminal closed (SIGHUP)" ;; INT) want=130; why="interrupted (Ctrl-C)" ;; TERM) want=143; why="terminated (SIGTERM)" ;; PIPE) want=141; why="log output closed (SIGPIPE — terminal gone?)" ;; esac
  [[ "$rc" == "$want" ]] || fail "SIG${sig} 종료 코드: $rc"
  [[ "$(cat "$M/rec")" == "stopped|#12: ${why}" ]] || fail "SIG${sig}: 사유: $(cat "$M/rec")"
  [[ "$(calls curl)" == 1 && "$(jq -s '[.[] | select(.cmd == "gh" and .args[1] == "comment")] | length' "$M/calls.jsonl")" == 1 ]] || fail "SIG${sig}: 보고가 한 번이 아님"
  out="$(slack_text)"
  if [[ "$sig" == INT ]]; then
    grep -qF "$L/12|#12>: ${why}" <<<"$out" && ! grep -qF '<@U1>' <<<"$out" || fail "Ctrl-C 는 멘션 없이 알려야 함: $out"
  else
    grep -qF "<@U1> $L/12|#12>: ${why}" <<<"$out" || fail "SIG${sig}: Slack: $out"
  fi
  [[ ! -e "$M/lock" ]] || fail "SIG${sig}: 잠금을 풀지 않음"
done
rc="$(stop_case ok)"; [[ "$rc" == 0 && ! -s "$M/calls.jsonl" && ! -e "$M/rec" && ! -e "$M/lock" ]] || fail "정상 종료인데 보고했거나 잠금이 남음(rc $rc): $(cat "$M/calls.jsonl")"
rc="$(stop_case die 'LOCK_HELD=0; STOP_ISSUE=; CUR_N=')"   # 이미 도는 루프와 겹친 실행: 시작 전에 멈춘다
[[ "$rc" == 1 && "$(calls curl)" == 0 && "$(calls gh)" == 0 && "$(calls osascript)" == 1 && -d "$M/lock" ]] || fail "잠금을 못 잡은 실행은 Slack·GitHub 없이 데스크톱만, 남의 잠금은 그대로여야 함(rc $rc): $(cat "$M/calls.jsonl")"
rc="$(stop_case die 'SLACK_WEBHOOK_URL=')"; [[ "$rc" == 1 && "$(calls curl)" == 0 && "$(calls gh)" == 3 ]] || fail "웹훅이 없으면 Slack 만 빠져야 함: $(cat "$M/calls.jsonl")"
rc="$(stop_case ok 'notify "Ticket done" "#12 T01 & co — PR #34, 5m" done; STOP_ISSUE=')"
out="$(slack_text)"; [[ "$rc" == 0 && "$out" == ":white_check_mark: *Ticket done* · o/r · "*$'\n'"$L/12|#12> T01 &amp; co — PR $L/34|#34>, 5m" ]] || fail "완료 알림: $out"
rc="$(stop_case ok 'post_merge_flaky_record 12 /secret/dir/.ticket-loop/post-merge-12.log /secret/dir/.ticket-loop/post-merge-12-retry.log 2640 300')"
[[ "$rc" == 0 && ! -e "$M/rec" ]] || fail "플레이크 기록이 멈춤으로 처리됨(rc $rc)"
[[ "$(jq -rs '[.[] | select(.cmd == "gh") | .args[0:2] | join(" ")] | join(",")' "$M/calls.jsonl")" == "issue comment" ]] || fail "플레이크 기록은 코멘트 하나뿐이어야 한다(라벨 없음): $(jq -c . "$M/calls.jsonl")"
out="$(gh_comment)"
for want in $'12\n**ticket-loop 병합 뒤 검증 재시도 통과** — 플레이크 의심' '첫 실행 2640초 만에 실패' '300초 만에 통과' '- PR #34 병합 뒤' '- 머신 `' '`post-merge-12.log`(첫 실행), `post-merge-12-retry.log`(재실행)'; do
  grep -qF -- "$want" <<<"$out" || fail "플레이크 코멘트에 '$want' 없음: $out"
done
! grep -q '/secret/dir\|worker-screen-line\|loop-stopped' <<<"$out" || fail "플레이크 코멘트에 로컬 경로·로그 본문·멈춤 라벨이 실림: $out"
out="$(slack_text)"
[[ "$(calls curl)" == 1 && "$(calls osascript)" == 1 && "$out" == ":warning: *Post-merge check passed on retry* · o/r · "*$'\n'"$L/12|#12>: first run failed in 2640s, retry passed in 300s — likely flaky (logs post-merge-12.log, post-merge-12-retry.log)" ]] \
  || fail "플레이크 Slack 알림(아이콘·멘션 없음·로그 꼬리 없음): $out"
rc="$(stop_case ok 'REPO_URL=; slack_post "Ticket loop started" "1 ticket"$'"'"'\n'"'"'"#12 T01" start')"
out="$(slack_text)"; [[ "$out" == ":arrow_forward: *Ticket loop started* · o/r · "*$'\n1 ticket\n#12 T01' ]] || fail "시작 알림(저장소 URL 없으면 링크 없이): $out"
# 멈춤 기록(0.9): 수습 없이 멈춰도 한 번 남긴다 — 사람이 /loop-triage <id> 로 이어받을 자리. 종류는 STOP_KIND(없으면 other), 신호는 signal,
# set -e 는 unexpected_exit. 잠금을 못 잡은 실행은 남기지 않고, 무인 수습이 이미 남긴 멈춤(STOP_RECORD)은 다시 쓰지 않는다. set -u 아래에서
# 루프가 아직 채우지 않은 변수(BASE_BRANCH·MAIN_WT·ORIG_ARGS·PARENT …)가 비어 있어도 써져야 한다
stops() { ls "$M/.ticket-loop/stops/"*.json 2>/dev/null | grep -v '\.verdict\.json$' || true; }
rc="$(stop_case die)"; rec="$(stops)"
[[ "$rc" == 1 && "$(grep -c . <<<"$rec")" == 1 ]] || fail "die: 멈춤 기록이 하나가 아님(rc $rc): $rec"
jq -e --arg wt "$M/home/wt/issue-12" --arg dir "$M/.ticket-loop/stops" '.kind == "other" and .mode == "manual" and .issue == 12 and .pr == 34
  and (.reason | startswith("#12: PR #34 CI failed")) and .worker_worktree == $wt and .rerun == "bash scripts/ticket-loop.sh"
  and .verdict_file == ($dir + "/" + .id + ".verdict.json") and (.id | test("^[0-9]{8}-[0-9]{6}-12$")) and .logs.loop_from_byte > 0
  and .agent == "claude" and .base_branch == null and .spec == null' "$rec" >/dev/null || fail "die: 멈춤 기록 내용: $(cat "$rec")"
grep -qF "멈춤 기록 \`.ticket-loop/stops/$(basename "$rec")\`" <<<"$(gh_comment)" && grep -qF "\`/loop-triage $(basename "$rec" .json)\`" <<<"$(gh_comment)" \
  || fail "die: GitHub 코멘트에 멈춤 기록·/loop-triage 안내가 없음: $(gh_comment)"
rc="$(stop_case die 'ORIG_ARGS=(--parent 96 "a b"); STOP_KIND=ci_failed; BASE_BRANCH=main; PARENT=96')"; rec="$(stops)"
jq -e '.rerun == "bash scripts/ticket-loop.sh --parent 96 a\\ b" and .kind == "ci_failed" and .base_branch == "main" and .spec == 96' "$rec" >/dev/null \
  || fail "멈춤 기록의 다시 실행할 명령·종류·스펙: $(cat "$rec")"
# 번호 지정(#46): 루프 끝(모든 번호 뒤 — 끝 검증 실패 등)에서 멈췄으면 마지막 번호를 남긴다. 시작 검사가 번호를 모두 건너뛴 실행이면 처음 번호
# 그대로 — 번호가 없으면 다시 돌릴 때 자동 선택이 된다
rc="$(stop_case die 'ORIG_ARGS=(5 --no-merge 6 7); TICKET_ARGS=(0 2 3); TICKETS=(5 6 7); TICKET_IDX=3')"
jq -e '.rerun == "bash scripts/ticket-loop.sh --no-merge 7"' "$(stops)" >/dev/null || fail "번호 지정 루프 끝 멈춤의 rerun: $(cat "$(stops)")"
rc="$(stop_case die 'ORIG_ARGS=(--no-merge "#5" 6); TICKET_ARGS=(1 2); TICKETS=(); TICKETS_GIVEN=1')"
jq -e '.rerun == "bash scripts/ticket-loop.sh --no-merge \\#5 6"' "$(stops)" >/dev/null || fail "번호를 모두 건너뛴 실행의 rerun: $(cat "$(stops)")"
rc="$(stop_case errexit)"; [[ "$(jq -r .kind "$(stops)")" == unexpected_exit ]] || fail "set -e 멈춤 기록의 종류가 unexpected_exit 가 아님"
rc="$(stop_case HUP)"; [[ "$(jq -r .kind "$(stops)")" == signal ]] || fail "신호 멈춤 기록의 종류가 signal 이 아님"
rc="$(stop_case die 'LOCK_HELD=0; STOP_ISSUE=; CUR_N=')"; [[ -z "$(stops)" ]] || fail "잠금을 못 잡은 실행이 멈춤 기록을 남김"
rc="$(stop_case die 'STOP_RECORD="$PWD/.ticket-loop/stops/20261016-154317-12.json"')"
[[ -z "$(stops)" ]] && grep -qF '`/loop-triage 20261016-154317-12`' <<<"$(gh_comment)" || fail "무인 수습이 남긴 기록이 있으면 새로 쓰지 않고 그 기록을 가리켜야 함: $(stops)"
# 무인 수습이 고쳐 이어 갈 때의 기록: 코멘트 하나(멈춤 라벨 없음, 홈 경로는 ~), Slack 은 :recycle: 에 멘션 없이
rc="$(stop_case ok 'STOP_ISSUE=; CUR_N=; STOP_RECORD="$PWD/.ticket-loop/stops/20261016-154317-12.json"; triage_resume_record 12 "#12: post-merge check failed. Check the log ($HOME/r/.ticket-loop/post-merge-12.log)" project "기대값을 새 열에 맞췄다" "fix PR #131 merged" "수정 PR #131 병합"')"
[[ "$rc" == 0 && "$(jq -rs '[.[] | select(.cmd == "gh") | .args[0:2] | join(" ")] | join(",")' "$M/calls.jsonl")" == "issue comment" ]] || fail "수습 이어 감 기록은 코멘트 하나뿐이어야 한다(rc $rc): $(jq -c . "$M/calls.jsonl")"
out="$(gh_comment)"
for want in $'12\n**ticket-loop 무인 수습 — 이어 감**' '- 멈춘 이유: #12: post-merge check failed. Check the log (~/r/.ticket-loop/post-merge-12.log)' '- 분류 `project` — 기대값을 새 열에 맞췄다' '- 조치: 수정 PR #131 병합. 루프는 멈춘 자리에서 이어 갔다' '멈춤 기록 `.ticket-loop/stops/20261016-154317-12.json`'; do
  grep -qF -- "$want" <<<"$out" || fail "수습 이어 감 코멘트에 '$want' 없음: $out"
done
! grep -qF "$M/home" <<<"$out" || fail "수습 이어 감 코멘트에 홈 경로가 그대로 실림: $out"
out="$(slack_text)"; [[ "$out" == ":recycle: *Triage fixed it — loop continues* · o/r · "*$'\n'"$L/12|#12>: 기대값을 새 열에 맞췄다 (fix PR $L/131|#131> merged)" ]] || fail "수습 이어 감 Slack(아이콘·멘션 없음): $out"
# #10 사용량 한도 멈춤: 종류 usage_limit 가 멈춤 기록(manual — 수습 없이 멈춤)에 남고, Slack 제목에 "worker hit the usage limit", 본문·GitHub 코멘트·
# 데스크톱 알림에 사유(그 줄·재설정 문구)가 worker_no_pr 과 같은 길로 실린다
UL_REASON="#12: worker hit the usage limit: You've hit the usage limit — Try again at 15:00. No triage (it would hit the same limit) — rerun the loop after the limit resets. The issue-12 worktree is kept in Orca."
rc="$(stop_case ok 'STOP_KIND=usage_limit; die "'"$UL_REASON"'"')"; rec="$(stops)"
[[ "$rc" == 1 && "$(cat "$M/rec")" == "stopped|$UL_REASON" ]] || fail "usage_limit: 종료 코드·티켓 기록(rc $rc): $(cat "$M/rec")"
out="$(slack_text)"
[[ "$out" == ":octagonal_sign: *Ticket loop stopped — worker hit the usage limit* · o/r · "* ]] && grep -qF "<@U1> $L/12|#12>: worker hit the usage limit: You've hit the usage limit — Try again at 15:00." <<<"$out" \
  || fail "usage_limit: Slack 제목·본문: $out"
[[ "$(jq -rs '[.[] | select(.cmd == "osascript")][0].args[-2]' "$M/calls.jsonl")" == "Ticket loop stopped — worker hit the usage limit" ]] || fail "usage_limit: 데스크톱 알림 제목"
grep -qF $'12\n**ticket-loop 중단** — #12: worker hit the usage limit: You\'ve hit the usage limit — Try again at 15:00.' <<<"$(gh_comment)" || fail "usage_limit: GitHub 코멘트: $(gh_comment)"
[[ "$(grep -c . <<<"$rec")" == 1 ]] && jq -e --arg r "$UL_REASON" '.kind == "usage_limit" and .mode == "manual" and .issue == 12 and .reason == $r' "$rec" >/dev/null || fail "usage_limit: 멈춤 기록: $(cat "$rec")"
rc="$(stop_case die 'STOP_KIND=worker_no_pr')"; grep -qF ':octagonal_sign: *Ticket loop stopped* · o/r' <<<"$(slack_text)" || fail "worker_no_pr 제목이 바뀜: $(slack_text)"
# 오래 기다리는 중(bg_wait)에 루프 pid 에만 온 신호도 바로 처리하고 기다리던 자식을 끝낸다. 포그라운드 자식이면 bash 가 trap 을 미뤄
# PR 대기 내내 먹히지 않았다(0.8.8 실측: 더미 저장소·cmux 에서 SIGHUP 이 2분 뒤 처리). bg_wait 는 종료 코드를 돌려주고 set +e 로 돈다
rm -rf "$M/calls.jsonl" "$M/rec" "$M/lock"; : > "$M/calls.jsonl"; : > "$M/loop.log"
(cd "$M" && PATH="$M/bin:$PATH" CALLS="$M/calls.jsonl" HOME="$M/home" exec bash run.sh bgwait 2>/dev/null) & bp=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -f 'sleep 31.7' >/dev/null && break; sleep 0.3; done
t0="$(date +%s)"; kill -TERM "$bp"; rc=0; wait "$bp" || rc=$?; t1="$(date +%s)"
[[ "$rc" == 143 && $((t1 - t0)) -le 8 ]] || fail "bg_wait 중 루프 pid 에만 온 TERM 이 바로 처리되지 않음(rc $rc, $((t1 - t0))초)"
[[ "$(cat "$M/rec")" == "stopped|#12: terminated (SIGTERM)" && "$(calls curl)" == 1 ]] || fail "bg_wait 중 TERM: 보고가 다름: $(cat "$M/rec")"
sleep 0.5; ! pgrep -f 'sleep 31.7' >/dev/null || { pkill -f 'sleep 31.7'; fail "bg_wait 로 기다리던 자식이 남음"; }
rm -f "$M/bgcodes"; rc="$(stop_case bgcodes)"; [[ "$rc" == 0 && "$(cat "$M/bgcodes" 2>/dev/null)" == "after-false|3" ]] || fail "bg_wait 종료 코드·set +e: $(cat "$M/bgcodes" 2>/dev/null) (rc $rc)"
grep -q 'bg_wait wait_for_pr "${n}"' "$KIT/files/scripts/ticket-loop.sh" && grep -q 'bg_wait gh pr checks "$1" --watch' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -q 'bg_wait terminal_idle "${handle}"' "$KIT/files/scripts/ticket-loop.sh" && grep -q 'bg_wait pm_exec "$wt" "$POST_MERGE_CMD"' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -q 'bg_wait env LOOP_ROOT_PATH=.* "$WORKTREE_SETUP_CMD"' "$KIT/files/scripts/ticket-loop.sh" || fail "오래 기다리는 다섯 곳(PR·CI·수리 idle·병합 뒤 검증·워크트리 준비)이 bg_wait 를 쓰지 않음"
! grep -q 'pr="$(wait_for_pr' "$KIT/files/scripts/ticket-loop.sh" || fail "wait_for_pr 를 다시 커맨드 치환(포그라운드)으로 부른다"
# 본 스크립트의 연결: 사용자 설정 파일을 저장소 loop.env 보다 먼저 읽고, trap 은 잠금 전에, LOCK_HELD 는 잠금을 잡은 뒤, 티켓마다 STOP_ISSUE,
# 병합하면 멈춤 라벨을 뗀다. EXIT trap 은 on_exit 하나뿐
L1="$(grep -n 'source "$USER_LOOP_ENV"' "$KIT/files/scripts/ticket-loop.sh" | cut -d: -f1)"; L2="$(grep -n 'source "$LOOP_ENV"' "$KIT/files/scripts/ticket-loop.sh" | cut -d: -f1)"
[[ -n "$L1" && -n "$L2" && "$L1" -lt "$L2" ]] || fail "사용자 loop.env 를 저장소 loop.env 보다 먼저 읽지 않음"
grep -qF 'USER_LOOP_ENV="${XDG_CONFIG_HOME:-$HOME/.config}/ticket-loop/loop.env"' "$KIT/files/scripts/ticket-loop.sh" || fail "사용자 loop.env 경로가 바뀜"
grep -A3 "trap on_exit EXIT; trap 'on_signal HUP' HUP; trap 'on_signal INT' INT; trap 'on_signal TERM' TERM; trap 'on_signal PIPE' PIPE" "$KIT/files/scripts/ticket-loop.sh" | grep -A1 'mkdir "$LOCK_DIR"' | grep -q '^  LOCK_HELD=1$' || fail "trap(잠금 전)·LOCK_HELD=1(잠금 뒤) 순서가 아님"
[[ "$(grep -c 'trap .* EXIT' "$KIT/files/scripts/ticket-loop.sh")" == 1 ]] || fail "EXIT trap 이 on_exit 하나가 아님"
grep -q 'STOP_ISSUE="$n"$' "$KIT/files/scripts/ticket-loop.sh" && grep -qF -- '--remove-label "$STOPPED_LABEL"' "$KIT/files/scripts/ticket-loop.sh" || fail "run_ticket 이 STOP_ISSUE 를 두거나 병합 뒤 멈춤 라벨을 떼지 않음"
echo "ok  알림·멈춤 보고(Slack·GitHub 기록, die·set -e·신호, 긴 대기 중 신호, 잠금)"

# 메인 고리의 GitHub 조회 실패(#8): 시작 전 첫 계산이 실패하면 die, 티켓 사이의 재계산이 실패하면 PICK_RETRY_SEC 동안 PICK_RETRY_EVERY_SEC 마다
# 다시 해 보고(그 사이 회복하면 이어 간다) 그래도 실패하면 "could not list tickets (GitHub)" 로 멈춘다 — 처리 중인 티켓이 없으니 티켓 기록·이슈
# 코멘트 없이 알림(stopped — finished 가 아님)과 멈춤 기록(other)만. 번호를 직접 준 실행은 사전 검사의 조회가 실패하면 die(통과시키지 않음).
# 메인 고리(done_count=0 부터 끝까지)를 가짜 run_ticket·조회 gh($GF)·알림(curl·osascript — $M)으로 그대로 돌린다
ML="$(cd "$T" && pwd -P)/mainloop"; mkdir -p "$ML/bin"
cp "$M/bin/curl" "$M/bin/osascript" "$GF/bin/gh" "$ML/bin/"; cp "$GF/issues.json" "$GF/prs.json" "$ML/"
{ sed -n '/^# ----- 알림 · 멈춤 보고 -----/,/^# ----- 알림 · 멈춤 보고 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh"; cat "$GF/fn.sh"; } > "$ML/fn.sh"
sed -n '/^\[\[ $TICKETS_GIVEN -eq 0 \]\] || given_tickets_check$/,/^\[\[ $pick_rc -ne 1 \]\] || die/p' "$KIT/files/scripts/ticket-loop.sh" > "$ML/prestart.sh"
sed -n '/^done_count=0$/,$p' "$KIT/files/scripts/ticket-loop.sh" > "$ML/loop.sh"
[[ "$(grep -c . "$ML/prestart.sh")" == 3 ]] && grep -q 'pick_targets' "$ML/prestart.sh" && grep -q '^while :; do' "$ML/loop.sh" && grep -q 'notify "Ticket loop finished"' "$ML/loop.sh" || fail "메인 고리를 찾지 못함"
cat > "$ML/run.sh" <<'EOF'
set -euo pipefail
ROOT="$PWD"; MAIN_WT="$PWD"; OWNER_REPO=o/r; BASE_BRANCH=main; BACKEND=cmux; BACKEND_NAME=cmux; AGENT=claude; PARENT="${PARENT:-}"
SLACK_WEBHOOK_URL=https://hooks.example/x; SLACK_MENTION="<@U1>"; STOPPED_LABEL=loop-stopped
BRANCH_PREFIX=issue-; READY_LABEL=ready-for-agent; SCOPE_LABEL=""; IN_REVIEW_LABEL=in-review; ORDER_REGEX="^T(?<n>[0-9]+)"
LOG_FILE="$PWD/loop.log"; : > "$LOG_FILE"; LOCK_DIR="$PWD/lock"
PICK_RETRY_SEC="${PICK_RETRY_SEC:-2}"; PICK_RETRY_EVERY_SEC=1; PICK_RECHECK_SEC=0; MAX="${MAX:-0}"; NEXT_TARGETS_SET=0; NEXT_TARGETS=""; TRIAGE_USED=0; CLOSED_SPECS=""
# shellcheck disable=SC2206
TICKETS=(${TICKETS_IN:-})
# 인자 파싱이 남기는 것: 처음 인자(옵션 OPTS_IN 뒤에 번호), 번호 인자의 자리, 번호 지정 여부
# shellcheck disable=SC2206
OPTS=(${OPTS_IN:-}); ORIG_ARGS=(${OPTS[@]+"${OPTS[@]}"} ${TICKETS[@]+"${TICKETS[@]}"}); TICKET_ARGS=()
for (( i = ${#OPTS[@]}; i < ${#ORIG_ARGS[@]}; i++ )); do TICKET_ARGS+=("$i"); done
TICKETS_GIVEN=0; [[ ${#TICKETS[@]} -eq 0 ]] || TICKETS_GIVEN=1
log() { case "$1" in title|step|ok|warn|err) shift ;; esac; printf '[2026-10-22 10:00:00] %s\n' "$*" >> "$LOG_FILE"; }
record_ticket() { echo "record $1" >> ev; }
run_ticket() { echo "run $1 $2" >> ev; echo "run $1" >> order; [[ "$1" != "${DIE_AT:-x}" ]] || die "#$1: boom"; }
pm_flush_end() { echo flush >> order; }; pm_spec_closed() { :; }; close_spec_if_done() { echo spec >> order; }; write_spec_report() { :; }; suggest_retro() { :; }
# 훑기(#81) — 티켓·스펙 닫기·끝 검증과의 순서를 order 에 남긴다. SWEEP_FAIL 이면 그 안의 명령이 실패한다(루프는 멈추지 않아야 한다)
sweep_merged() { echo sweep >> order; [[ -z "${SWEEP_FAIL:-}" ]] || { false; echo "sweep went on" >> order; }; }
source fn.sh
REPO_URL=https://github.com/o/r
trap on_exit EXIT; trap 'on_signal HUP' HUP; trap 'on_signal INT' INT; trap 'on_signal TERM' TERM; trap 'on_signal PIPE' PIPE
mkdir "$LOCK_DIR"; LOCK_HELD=1
CUR_N=""; STOP_ISSUE=""
if [[ "${MODE:-loop}" == prestart ]]; then source prestart.sh; printf '%s\n' "$targets" >> ev; exit 0; fi
targets=$'11\tT11'   # 시작 전 첫 계산의 결과 — 그 다음부터는 고리가 다시 계산한다
source loop.sh
EOF
mlcase() {  # 환경(VAR=값 …) → 종료 코드. 결과는 $ML/{ev,loop.log,calls.jsonl,.ticket-loop/stops}
  rm -rf "$ML/lock" "$ML/.ticket-loop" "$ML/n" "$ML/k"; : > "$ML/calls.jsonl"; : > "$ML/ev"; : > "$ML/order"
  local rc=0
  (cd "$ML" && env PATH="$ML/bin:$PATH" CALLS="$ML/calls.jsonl" HOME="$ML/home" GF="$ML" "$@" bash run.sh 2>"$ML/err") || rc=$?
  echo "$rc"
}
mlgh() { jq -rs '[.[] | select(.cmd == "gh") | .args[0:2] | join(" ")] | join(",")' "$ML/calls.jsonl"; }
mlnotify() { jq -rs '[.[] | select(.cmd == "osascript") | .args[-2]] | join(",")' "$ML/calls.jsonl"; }   # 데스크톱 알림 제목들
mlslack() { jq -rs '[.[] | select(.cmd == "curl")][0].args as $a | $a[($a | index("--data")) + 1] | fromjson | .text' "$ML/calls.jsonl"; }
mlstops() { ls "$ML/.ticket-loop/stops/"*.json 2>/dev/null | grep -v '\.verdict\.json$' || true; }
mlretries() { grep -c 'could not list tickets (GitHub) — retrying in 1s (for up to' "$ML/loop.log" || true; }
# 조회가 성공하면 전과 같다: 티켓마다 다시 계산해 #11·#12 를 돌고 "No more tickets" 로 끝난다(finished 알림, 멈춤 기록 없음, 재시도 줄 없음)
rc="$(mlcase)"
[[ "$rc" == 0 && "$(cat "$ML/ev")" == $'run 11 T11\nrun 12 T12' && "$(mlnotify)" == "Ticket loop finished" && -z "$(mlstops)" && "$(mlretries)" == 0 ]] \
  && grep -q 'No more tickets to process.' "$ML/loop.log" || fail "메인 고리(조회 성공): rc $rc / $(cat "$ML/ev") / $(mlnotify) / $(cat "$ML/loop.log")"
# 티켓 사이의 재계산이 두 번 실패하고 회복하면 이어 간다(재시도 줄 둘, finished)
rc="$(mlcase LIST_FAIL_FROM=1 LIST_FAIL_TO=2 PICK_RETRY_SEC=60)"
[[ "$rc" == 0 && "$(cat "$ML/ev")" == $'run 11 T11\nrun 12 T12' && "$(mlretries)" == 2 && "$(mlnotify)" == "Ticket loop finished" && -z "$(mlstops)" ]] \
  || fail "메인 고리(조회가 잠깐 실패 뒤 회복): rc $rc / $(cat "$ML/ev") / 재시도 $(mlretries) / $(mlnotify) / $(cat "$ML/loop.log")"
# 재계산이 PICK_RETRY_SEC 내내 실패하면 멈춘다 — 사유 "could not list tickets (GitHub)", 알림은 stopped(멘션 있음), 티켓 기록·GitHub 코멘트 없음,
# 멈춤 기록은 other(이슈 없음), 잠금은 푼다. 전에는 빈 목록으로 읽어 "No more tickets" 로 정상 종료하고 finished 알림을 보냈다
t0="$(date +%s)"; rc="$(mlcase LIST_FAIL_FROM=1 PICK_RETRY_SEC=2)"; t1="$(date +%s)"
[[ "$rc" == 1 && "$(cat "$ML/ev")" == "run 11 T11" && "$(mlretries)" -ge 1 && $((t1 - t0)) -ge 2 && $((t1 - t0)) -le 20 ]] \
  && grep -q 'ERROR: could not list tickets (GitHub)$' "$ML/loop.log" && ! grep -q 'No more tickets' "$ML/loop.log" \
  || fail "메인 고리(조회 실패가 이어짐): rc $rc / $(cat "$ML/ev") / 재시도 $(mlretries) / $((t1 - t0))초 / $(cat "$ML/loop.log")"
[[ "$(mlnotify)" == "Ticket loop stopped" ]] && [[ "$(mlslack)" == ":octagonal_sign: *Ticket loop stopped* · o/r · "*$'\n'"<@U1> could not list tickets (GitHub)"* ]] \
  || fail "조회 실패 멈춤의 알림: $(mlnotify) / $(mlslack)"
[[ "$(mlgh)" != *"issue comment"* && "$(mlgh)" != *"issue edit"* && "$(mlgh)" != *"label create"* ]] || fail "조회 실패 멈춤이 이슈에 코멘트·라벨을 남김(처리 중인 티켓이 없다): $(mlgh)"
rec="$(mlstops)"; [[ "$(grep -c . <<<"$rec")" == 1 ]] || fail "조회 실패 멈춤 기록이 하나가 아님: $rec"
jq -e '.kind == "other" and .mode == "manual" and .issue == null and .pr == null and .reason == "could not list tickets (GitHub)"' "$rec" >/dev/null || fail "조회 실패 멈춤 기록 내용: $(cat "$rec")"
[[ ! -e "$ML/lock" ]] || fail "조회 실패 멈춤이 잠금을 풀지 않음"
# 시작 전 첫 계산이 실패하면 바로 die(재시도 없이 — 사람이 앞에 있다). 성공하면 목록 그대로
rc="$(mlcase MODE=prestart)"; [[ "$rc" == 0 && "$(cat "$ML/ev")" == $'11\tT11\n12\tT12' ]] || fail "시작 전 첫 계산(성공): rc $rc / $(cat "$ML/ev")"
rc="$(mlcase MODE=prestart LIST_FAIL_FROM=1)"
[[ "$rc" == 1 && -z "$(cat "$ML/ev")" && "$(mlretries)" == 0 && "$(mlnotify)" == "Ticket loop stopped" ]] && grep -q 'ERROR: could not list tickets (GitHub)$' "$ML/loop.log" \
  || fail "시작 전 첫 계산(실패 → die): rc $rc / $(cat "$ML/ev") / $(mlnotify) / $(cat "$ML/loop.log")"
# 번호를 직접 준 실행: 사전 검사의 blocked_by·open_pr_for 가 실패하면 die(통과시키지 않는다). 막힘·PR 열림·통과는 전과 같다
rc="$(mlcase TICKETS_IN=12)"; [[ "$rc" == 0 && "$(cat "$ML/ev")" == "run 12 T12" ]] || fail "번호 지정(통과): rc $rc / $(cat "$ML/ev")"
for c in "FAIL_BLOCKED=12|#12: could not check blocking issues (GitHub)" "FAIL_PR=1|#12: could not check for an open PR (GitHub)" "BLOCKED_OUT=1|#12: blocked by an open issue"; do
  rc="$(mlcase TICKETS_IN=12 "${c%%|*}")"
  [[ "$rc" == 1 && -z "$(cat "$ML/ev")" && "$(mlnotify)" == "Ticket loop stopped" ]] && grep -qF "ERROR: ${c#*|}" "$ML/loop.log" \
    || fail "번호 지정(${c%%|*}): 멈추지 않거나 사유가 다름(rc $rc): $(cat "$ML/ev") / $(cat "$ML/loop.log")"
done
cp "$ML/prs.json" "$ML/prs.bak"; echo '[{"number":120,"headRefName":"issue-12"}]' > "$ML/prs.json"
rc="$(mlcase TICKETS_IN=12)"; [[ "$rc" == 1 ]] && grep -qF 'ERROR: #12: a PR is already open' "$ML/loop.log" || fail "번호 지정(PR 열림): rc $rc / $(cat "$ML/loop.log")"
mv "$ML/prs.bak" "$ML/prs.json"
echo "ok  메인 고리의 GitHub 조회 실패 — 시작 전 die, 티켓 사이 재시도 뒤 멈춤(could not list tickets, 코멘트 없이 알림·멈춤 기록만), 번호 지정은 die"

# 번호 지정 실행(#46·#53). 시작 검사(given_tickets_check — 시작 전 첫 계산 앞): 닫힌 번호는 skip 줄을 남기고 목록에서 빠지고, 모두 닫혔으면 빈 목록이다.
# 스펙 이슈(하위 이슈 있음)는 모두 적어 워크트리를 만들기 전에 멈춘다 — 다시 실행할 명령은 처음 번호 그대로. 조회가 실패하면 멈춘다
rc="$(mlcase MODE=prestart TICKETS_IN='11 12 13' CLOSED_IN=12)"
[[ "$rc" == 0 && "$(cat "$ML/ev")" == $'11\tT11\n13\tT13' ]] && grep -qF 'skip #12 (T12): already closed' "$ML/loop.log" || fail "번호 지정 시작 검사(닫힌 번호): rc $rc / $(cat "$ML/ev") / $(cat "$ML/loop.log")"
rc="$(mlcase MODE=prestart TICKETS_IN='11 12' CLOSED_IN='11 12')"
[[ "$rc" == 0 && -z "$(cat "$ML/ev")" && "$(grep -c 'already closed' "$ML/loop.log")" == 2 ]] && [[ "$(mlgh)" != *"issue list"* ]] || fail "번호 지정 시작 검사(모두 닫힘 — 자동 선택으로 바뀌면 안 됨): rc $rc / $(cat "$ML/ev") / $(mlgh)"
rc="$(mlcase MODE=prestart TICKETS_IN='11 40 41' SPEC_IN='40:5:1 41:2:2')"; rec="$(mlstops)"
[[ "$rc" == 1 && -z "$(cat "$ML/ev")" ]] && grep -qxF '[2026-10-22 10:00:00] ERROR: #40 (T40) is a spec issue with 4 open sub-issues — run them with: bash scripts/ticket-loop.sh --parent 40; #41 (T41) is a spec issue whose sub-issues are all closed — nothing to implement; close the spec instead' "$ML/loop.log" \
  && jq -e '.rerun == "bash scripts/ticket-loop.sh 11 40 41"' "$rec" >/dev/null || fail "번호 지정 시작 검사(스펙 이슈 둘): rc $rc / $(cat "$ML/loop.log") / $(cat "$rec" 2>/dev/null)"
rc="$(mlcase MODE=prestart TICKETS_IN='11 12' FAIL_SUBS=12)"
[[ "$rc" == 1 && -z "$(cat "$ML/ev")" ]] && grep -qF 'ERROR: #12: could not look up the issue (GitHub)' "$ML/loop.log" || fail "번호 지정 시작 검사(조회 실패): rc $rc / $(cat "$ML/loop.log")"
# 메인 고리: 시작 검사 뒤에 닫힌 번호는 건너뛰고 --max 에 세지 않는다. 스펙 이슈가 되었으면 멈춘다. 처음 조회가 실패하면 멈춘다
rc="$(mlcase TICKETS_IN='11 12 13' CLOSED_IN=12 MAX=2)"
[[ "$rc" == 0 && "$(cat "$ML/ev")" == $'run 11 T11\nrun 13 T13' ]] && grep -qF 'skip #12 (T12): closed since the run started' "$ML/loop.log" && grep -qF -- '--max 2 reached' "$ML/loop.log" \
  && grep -qF 'done: 2 tickets' "$ML/loop.log" || fail "번호 지정(도중에 닫힌 번호 — 건너뛰고 --max 에 세지 않음): rc $rc / $(cat "$ML/ev") / $(cat "$ML/loop.log")"
rc="$(mlcase TICKETS_IN='11 40' SPEC_IN=40:3:0)"
[[ "$rc" == 1 && "$(cat "$ML/ev")" == "run 11 T11" ]] && grep -qF 'ERROR: #40 (T40) is a spec issue with 3 open sub-issues — run them with: bash scripts/ticket-loop.sh --parent 40' "$ML/loop.log" \
  || fail "번호 지정(스펙 이슈 — 워커 없이 멈춤): rc $rc / $(cat "$ML/ev") / $(cat "$ML/loop.log")"
rc="$(mlcase TICKETS_IN=12 FAIL_SUBS=12)"; [[ "$rc" == 1 && -z "$(cat "$ML/ev")" ]] && grep -qF 'ERROR: #12: could not look up the issue (GitHub)' "$ML/loop.log" || fail "번호 지정(조회 실패): rc $rc / $(cat "$ML/loop.log")"
# 다시 실행할 명령(#46): 옵션은 처음 그대로, 번호는 멈춘 티켓부터 — 이미 끝낸 번호(병합·PR만 연 번호)는 빠진다
rc="$(mlcase TICKETS_IN='11 12 13' OPTS_IN='--max 5 --no-merge' DIE_AT=12)"; rec="$(mlstops)"
[[ "$rc" == 1 && "$(cat "$ML/ev")" == $'run 11 T11\nrun 12 T12' ]] && jq -e '.rerun == "bash scripts/ticket-loop.sh --max 5 --no-merge 12 13"' "$rec" >/dev/null \
  || fail "번호 지정 중간 멈춤의 rerun: rc $rc / $(cat "$rec" 2>/dev/null)"
echo "ok  번호 지정 실행 — 닫힌 번호 건너뜀(시작·도중, --max 에 안 셈), 스펙 이슈는 워커 없이 멈춤, rerun 은 남은 번호만(#46·#53)"

# 훑는 때(#81): 시작할 때(대상 조회 전 — 위 #67 의 배선 검사)에 더해, 티켓 하나가 끝나고 다음 티켓을 시작하기 전(번호 지정·자동 선택 모두)과 실행 끝
# (스펙 닫기·끝 검증 전)에 돈다. 첫 티켓 앞과 마지막 티켓 뒤에 겹쳐 돌지 않고, 멈춘 실행은 끝의 훑기를 하지 않는다. 훑기 안의 명령이 실패해도 루프는 간다
mlorder() { paste -sd , "$ML/order"; }
rc="$(mlcase)"; [[ "$rc" == 0 && "$(mlorder)" == "run 11,sweep,run 12,sweep,spec,flush" ]] || fail "#81: 자동 선택 실행의 훑는 때: rc $rc / $(mlorder)"
rc="$(mlcase TICKETS_IN='11 12 13' CLOSED_IN=12)"; [[ "$rc" == 0 && "$(mlorder)" == "run 11,sweep,run 13,sweep,spec,flush" ]] || fail "#81: 번호 지정 실행의 훑는 때(닫힌 번호는 건너뜀): rc $rc / $(mlorder)"
rc="$(mlcase TICKETS_IN=12)"; [[ "$rc" == 0 && "$(mlorder)" == "run 12,sweep,spec,flush" ]] || fail "#81: 티켓 하나인 실행의 훑는 때: rc $rc / $(mlorder)"
rc="$(mlcase TICKETS_IN='11 12' MAX=1)"; [[ "$rc" == 0 && "$(mlorder)" == "run 11,sweep,spec,flush" ]] || fail "#81: --max 로 끝난 실행의 훑는 때: rc $rc / $(mlorder)"
rc="$(mlcase TICKETS_IN='11 12' DIE_AT=12)"; [[ "$rc" == 1 && "$(mlorder)" == "run 11,sweep,run 12" ]] || fail "#81: 멈춘 실행이 끝의 훑기를 돌림: rc $rc / $(mlorder)"
rc="$(mlcase SWEEP_FAIL=1)"
[[ "$rc" == 0 && "$(mlorder)" == "run 11,sweep,sweep went on,run 12,sweep,sweep went on,spec,flush" && "$(mlnotify)" == "Ticket loop finished" && -z "$(mlstops)" ]] \
  || fail "#81: 훑기 안의 실패가 루프를 멈춤: rc $rc / $(mlorder) / $(cat "$ML/loop.log")"
grep -F 'log "No tickets to process."' "$KIT/files/scripts/ticket-loop.sh" | grep -q 'pm_flush_end' && ! grep -F 'log "No tickets to process."' "$KIT/files/scripts/ticket-loop.sh" | grep -q 'sweep_merged' \
  || fail "#81: 대상 없이 끝나는 실행은 시작할 때의 훑기로 충분하다(끝의 훑기를 또 돌리지 않는다)"
echo "ok  훑는 때 — 티켓 사이(다음 티켓 앞)·실행 끝(스펙 닫기·끝 검증 전), 멈추면 없음, 훑기의 실패는 루프를 멈추지 않음(#81)"

# 메인 고리의 성공한 빈 응답(#22): 티켓 사이의 재계산이 후보 0행이면 PICK_RECHECK_SEC 뒤 한 번 더 — 회복하면 다음 티켓을 고른다(전에는
# "No more tickets" 로 끝나고 finished 알림). 두 번 다 비고 --parent 의 스펙에 열린 하위 이슈가 남으면 PICK_RETRY_SEC 동안 다시 해 본 뒤
# 사유 "ticket list empty but spec #N has open sub-issues" 로 멈춘다(stopped 알림·멈춤 기록 other, finished 없음). 두 번 다 비고 --parent 가
# 없거나 열린 하위 이슈가 0 이면 지금처럼 끝난다. 모두 걸러진 빈 목록은 재확인 없이 끝난다. 시작 전 첫 계산의 0행은 재확인 없이 빈 목록(die 아님)
mlempty() { grep -c "$E0" "$ML/loop.log" || true; }; mlrecheck() { grep -c "$RC" "$ML/loop.log" || true; }
rc="$(mlcase LIST_EMPTY_FROM=1 LIST_EMPTY_TO=1)"
[[ "$rc" == 0 && "$(cat "$ML/ev")" == $'run 11 T11\nrun 12 T12' && "$(mlempty)" == 1 && "$(mlrecheck)" == 1 && "$(mlnotify)" == "Ticket loop finished" && -z "$(mlstops)" ]] \
  || fail "메인 고리(issue list 가 한 번 빔 → 재확인 뒤 다음 티켓): rc $rc / $(cat "$ML/ev") / 0행 $(mlempty) 재확인 $(mlrecheck) / $(mlnotify) / $(cat "$ML/loop.log")"
rc="$(mlcase PARENT=40 KIDS_OUT="$K2" KIDS_EMPTY_FROM=1 KIDS_EMPTY_TO=1)"
[[ "$rc" == 0 && "$(cat "$ML/ev")" == $'run 11 T11\nrun 12 T12' && "$(mlempty)" == 1 && "$(mlrecheck)" == 1 && "$(mlnotify)" == "Ticket loop finished" && -z "$(mlstops)" ]] \
  || fail "메인 고리(--parent 의 sub_issues 가 한 번 빔 → 재확인 뒤 다음 티켓): rc $rc / $(cat "$ML/ev") / 0행 $(mlempty) 재확인 $(mlrecheck) / $(mlnotify) / $(cat "$ML/loop.log")"
EMPTY_WHY='ticket list empty but spec #40 has open sub-issues'
t0="$(date +%s)"; rc="$(mlcase PARENT=40 KIDS_OUT="$K2" SPEC_SUMMARY='2 0' LIST_EMPTY_FROM=1 PICK_RETRY_SEC=2)"; t1="$(date +%s)"
[[ "$rc" == 1 && "$(cat "$ML/ev")" == "run 11 T11" && "$(mlrecheck)" -ge 2 && $((t1 - t0)) -ge 2 && $((t1 - t0)) -le 20 ]] \
  && grep -q "ERROR: ${EMPTY_WHY}\$" "$ML/loop.log" && grep -q "${EMPTY_WHY} — retrying in 1s (for up to" "$ML/loop.log" && grep -qF "$NT" "$ML/loop.log" \
  && ! grep -q 'No more tickets' "$ML/loop.log" && ! grep -q 'could not list tickets' "$ML/loop.log" \
  || fail "메인 고리(두 번 다 빔, 스펙에 열린 하위 이슈 → 재시도 뒤 멈춤): rc $rc / $(cat "$ML/ev") / 재확인 $(mlrecheck) / $((t1 - t0))초 / $(cat "$ML/loop.log")"
[[ "$(mlnotify)" == "Ticket loop stopped" ]] && [[ "$(mlslack)" == ":octagonal_sign: *Ticket loop stopped* · o/r · "*$'\n'"<@U1> ticket list empty but spec <https://github.com/o/r/issues/40|#40> has open sub-issues"* ]] \
  || fail "빈 목록 불신 멈춤의 알림: $(mlnotify) / $(mlslack)"
[[ "$(mlgh)" != *"issue comment"* && "$(mlgh)" != *"issue edit"* ]] || fail "빈 목록 불신 멈춤이 이슈에 코멘트·라벨을 남김: $(mlgh)"
rec="$(mlstops)"; [[ "$(grep -c . <<<"$rec")" == 1 ]] && jq -e --arg w "$EMPTY_WHY" '.kind == "other" and .issue == null and .reason == $w' "$rec" >/dev/null || fail "빈 목록 불신 멈춤 기록: $rec / $(cat $rec 2>/dev/null)"
[[ ! -e "$ML/lock" ]] || fail "빈 목록 불신 멈춤이 잠금을 풀지 않음"
mlconfirmed() {   # 환경(VAR=값 …): 두 번 다 빈 목록이 확정돼 지금처럼 끝나야 한다(No more tickets, finished, 멈춤 기록 없음)
  local rc; rc="$(mlcase "$@")"
  [[ "$rc" == 0 && "$(cat "$ML/ev")" == "run 11 T11" && "$(mlempty)" == 2 && "$(mlrecheck)" == 1 && "$(mlnotify)" == "Ticket loop finished" && -z "$(mlstops)" ]] && grep -q 'No more tickets to process.' "$ML/loop.log" \
    || fail "메인 고리(두 번 다 빔, $* → 확정 뒤 끝): rc $rc / $(cat "$ML/ev") / 0행 $(mlempty) 재확인 $(mlrecheck) / $(mlnotify) / $(cat "$ML/loop.log")"
}
mlconfirmed LIST_EMPTY_FROM=1                                                     # --parent 없음
mlconfirmed PARENT=40 SPEC_SUMMARY='2 2' LIST_EMPTY_FROM=1                        # 스펙의 하위 이슈가 다 닫힘
mlconfirmed PARENT=40 SPEC_SUMMARY='2 0' KIDS_OUT="$K3" LIST_EMPTY_FROM=1          # 열린 것이 전부 ready 아님·in-review
rc="$(mlcase BLOCKED_OUT=1)"
[[ "$rc" == 0 && "$(cat "$ML/ev")" == "run 11 T11" && "$(mlempty)" == 0 && "$(mlrecheck)" == 0 && "$(mlnotify)" == "Ticket loop finished" ]] && grep -q 'skip #12 (T12): blocked by an open issue' "$ML/loop.log" && grep -q 'No more tickets to process.' "$ML/loop.log" \
  || fail "메인 고리(모두 걸러진 빈 목록 → 재확인 없이 끝): rc $rc / $(cat "$ML/ev") / 0행 $(mlempty) 재확인 $(mlrecheck) / $(cat "$ML/loop.log")"
rc="$(mlcase MODE=prestart LIST_EMPTY_FROM=1)"
[[ "$rc" == 0 && -z "$(cat "$ML/ev" | tr -d '\n')" && "$(mlempty)" == 1 && "$(mlrecheck)" == 0 && -z "$(mlnotify)" ]] || fail "시작 전 첫 계산(0행 → 재확인 없이 빈 목록): rc $rc / $(cat "$ML/ev") / 0행 $(mlempty) 재확인 $(mlrecheck) / $(mlnotify) / $(cat "$ML/loop.log")"
echo "ok  메인 고리의 성공한 빈 응답 — 재확인 뒤 이어 감, 스펙에 열린 하위 이슈가 남으면 재시도 뒤 멈춤, 확정된 빈 목록·모두 걸러진 목록은 끝, 시작 전은 재확인 없음"

# 무인 수습(0.9): triage 를 가짜 백엔드·gh·CI 로 그대로 부른다. 실제 git 저장소(bare origin 에 loop-triage 스킬 커밋)를 쓴다.
# 가짜 backend_worktree_create 는 프롬프트에서 판정 파일 경로를 읽어 VERDICT 를 써 둔다(빈 값이면 판정 없이 idle 로 남는다)
TG="$(cd "$T" && pwd -P)/triage"; mkdir -p "$TG/bin"
git -C "$TG" init -q --bare origin.git
git clone -q "$TG/origin.git" "$TG/repo" 2>/dev/null
mkdir -p "$TG/repo/.agents/skills/loop-triage"; echo skill > "$TG/repo/.agents/skills/loop-triage/SKILL.md"
git -C "$TG/repo" add -A && git -C "$TG/repo" -c user.name=t -c user.email=t@t commit -qm init && git -C "$TG/repo" push -q origin HEAD:main 2>/dev/null
git -C "$TG/repo" push -q origin "$(git -C "$TG/repo" -c user.name=t -c user.email=t@t commit-tree -m empty 4b825dc642cb6eb9a060e54bf8d69288fbee4904):refs/heads/noskill" 2>/dev/null
sed -n '/^# ----- 알림 · 멈춤 보고 -----/,/^# ----- 알림 · 멈춤 보고 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh" > "$TG/fn.sh"
sed -n '/^# ---------- 무인 수습 ----------/,/^# ---------- 티켓 기록 · 스펙 리포트 ----------/p' "$KIT/files/scripts/ticket-loop.sh" >> "$TG/fn.sh"
sed -n '/^idle_wait_ms() /p; /^GH_TRANSIENT_RE=/p; /^merge_pr() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" >> "$TG/fn.sh"
sed -n '/^session_active_recently() {/,/^}/p; /^session_log_newest() {/,/^}/p; /^claude_project_dir() /p' "$KIT/files/scripts/ticket-loop.sh" >> "$TG/fn.sh"   # wait_for_verdict 의 idle 가드(#11)
sed -n '/^# ----- 화면 분류 -----/,/^# ----- 화면 분류 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh" >> "$TG/fn.sh"   # 사용량 한도·확인 창(#10)
grep -q '^triage() {' "$TG/fn.sh" && grep -q '^wait_for_verdict() {' "$TG/fn.sh" && grep -q '^idle_wait_ms() ' "$TG/fn.sh" && grep -q '^merge_pr() {' "$TG/fn.sh" \
  && grep -q '^session_active_recently() {' "$TG/fn.sh" && grep -q '^claude_project_dir() ' "$TG/fn.sh" && grep -q '^screen_kind() {' "$TG/fn.sh" \
  || fail "무인 수습 블록을 찾지 못함"
for b in curl osascript; do cp "$M/bin/$b" "$TG/bin/$b"; done
cat > "$TG/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf "%s\x1e" "$@" | jq -Rsc '{cmd: "gh", args: (split("\u001e")[:-1])}' >> "$CALLS"
case "$1 $2" in
  "pr view") [[ -n "${PR_VIEW_JSON:-}" ]] && printf '%s\n' "$PR_VIEW_JSON" ;;
  "pr merge") exit "${MERGE_RC:-0}" ;;
  "issue view") echo "${ISSUE_STATE:-OPEN}" ;;
esac
EOF
chmod +x "$TG/bin/gh"
cat > "$TG/run.sh" <<'EOF'
set -euo pipefail
ROOT="$PWD"; MAIN_WT="$PWD"; OWNER_REPO=o/r; BASE_BRANCH="${BASE:-main}"; BACKEND=cmux; BACKEND_NAME=cmux; AGENT=claude; SKILL_PREFIX=/
SLACK_WEBHOOK_URL=https://hooks.example/x; SLACK_MENTION="<@U1>"; STOPPED_LABEL=loop-stopped
LOG_FILE="$PWD/.ticket-loop/loop.log"; mkdir -p .ticket-loop; : > "$LOG_FILE"
LOOP_TRIAGE="${LOOP_TRIAGE:-1}"; TRIAGE_MAX="${TRIAGE_MAX:-1}"; TRIAGE_TIMEOUT_SEC="${TRIAGE_TIMEOUT_SEC:-60}"; TRIAGE_LABEL=loop-triage; MERGE_METHOD=merge; GH_TRIES=3; GH_RETRY_SEC=0
PROGRESS_SEC=0; IDLE_WAIT_MS=1; STARTUP_GRACE_SEC=0; IDLE_RECHECK_SEC=0; IDLE_STRIKES=3; REOPEN_WATCH_SEC=0
log() { case "$1" in title|step|ok|warn|err) shift ;; esac; printf '[2026-10-16 15:43:17] %s\n' "$*" >> "$LOG_FILE"; }
dim_lines() { sed 's/^/  /' >> "$LOG_FILE"; }
record_ticket() { :; }
terminal_idle() { return 0; }; terminal_tail() { printf '%s\n' "${SCREEN:-same-screen}"; }
USAGE_LIMIT_REGEX="${USAGE_LIMIT_REGEX:-}"; PERMISSION_PROMPT_REGEX="${PERMISSION_PROMPT_REGEX:-}"; PROMPT_STALL_SEC=300
ensure_agent_started() { echo "started $1 $2" >> ev; }
backend_set_status() { echo "status $1 $2 ${4:-}" >> ev; }
backend_worktree_remove() { echo "remove $1 $2" >> ev; }
ci_expected() { [[ "${CI_EXPECTED:-1}" == 1 ]]; }
ci_passed() { echo "ci_passed $1" >> ev; [[ "${CI_PASS:-1}" == 1 ]]; }
backend_worktree_create() {
  local vfile
  printf '%s' "$2" > prompt.txt; echo "create $1 $3" >> ev
  [[ "${SPAWN_FAIL:-0}" == 0 ]] || die "fake create failed"
  WT="wt-$3"; WT_PATH="$PWD/tw/$3"; mkdir -p "$WT_PATH"; WT_BRANCH="$3"; HANDLE="h-$3"
  vfile="$(grep -oE '판정을 [^ ]+ 에' <<<"$2" | sed -e 's/^판정을 //' -e 's/ 에$//')"
  [[ -z "${VERDICT:-}" ]] || { printf '%s' "$VERDICT" > "$vfile.tmp"; mv "$vfile.tmp" "$vfile"; }
}
source "$FN"
LOCK_HELD="${LOCK:-1}"; REPO_URL=https://github.com/o/r
STOP_ISSUE=12; CUR_N=12; CUR_PR="${PR:-}"; CUR_TITLE=T12
rc=0; triage "$KIND" "${REASON:-#12: post-merge check failed}" || rc=$?
a_rc=""; a_note=""
if [[ -n "${AGAIN:-}" ]]; then a_rc=0; triage "$AGAIN" "again" || a_rc=$?; a_note="$TRIAGE_NOTE"; fi
jq -n --argjson rc "$rc" --arg note "$TRIAGE_NOTE" --arg result "$TRIAGE_RESULT" --arg fix "$TRIAGE_FIX_PR" --arg rec "$STOP_RECORD" \
  --arg kind "$STOP_KIND" --argjson used "$TRIAGE_USED" --arg a_rc "$a_rc" --arg a_note "$a_note" \
  '{rc: $rc, note: $note, result: $result, fix: $fix, rec: $rec, kind: $kind, used: $used, a_rc: $a_rc, a_note: $a_note}' > out.json
EOF
tcase() {  # 환경 설정(VAR=값 …) → $TG/repo/out.json, ev, calls.jsonl, prompt.txt
  (cd "$TG/repo" && rm -rf .ticket-loop ev prompt.txt out.json tw && : > "$TG/calls.jsonl" \
    && env PATH="$TG/bin:$PATH" CALLS="$TG/calls.jsonl" HOME="$TG/home" FN="$TG/fn.sh" "$@" bash "$TG/run.sh" 2>"$TG/err") || fail "triage 실행이 죽음($*): $(cat "$TG/err")"
}
o() { jq -r "$1" "$TG/repo/out.json"; }
tcalls() { jq -rs '[.[] | select(.cmd == "gh") | .args[0:2] | join(" ")] | join(",")' "$TG/calls.jsonl"; }
tslack() { jq -rs --argjson i "$1" '[.[] | select(.cmd == "curl")][$i].args as $a | $a[($a | index("--data")) + 1] | fromjson | .text' "$TG/calls.jsonl"; }
ncurl() { jq -s '[.[] | select(.cmd == "curl")] | length' "$TG/calls.jsonl"; }
PRV='{"state":"OPEN","baseRefName":"main","headRefName":"loop-triage-12-x"}'
V_FIX='{"verdict":"resume","category":"project","summary":"기대값을 새 열에 맞췄다","fix_pr":131,"pushed_to_pr":false,"kit_bug_report":null}'
# 1) 병합 뒤 검증 실패 → 수정 PR 로 resume: 라벨·CI·병합, 수습 워크트리 정리, 이어 감 기록, 멈춤 기록은 비운다(다음 멈춤이 새로 쓴다)
tcase KIND=post_merge_failed VERDICT="$V_FIX" PR_VIEW_JSON="$PRV"
[[ "$(o .rc)" == 0 && "$(o .fix)" == 131 && "$(o .rec)" == "" && "$(o .kind)" == "" && "$(o .used)" == 1 ]] || fail "수정 PR resume: $(cat "$TG/repo/out.json")"
[[ "$(o .result)" == "resumed (project, fix PR #131 merged): 기대값을 새 열에 맞췄다" ]] || fail "수정 PR resume 결과 문자열: $(o .result)"
[[ "$(tcalls)" == "pr view,label create,pr edit,pr merge,issue comment" ]] || fail "수정 PR resume 의 gh 호출 순서: $(tcalls)"
jq -e -s '[.[] | select(.cmd == "gh" and .args[1] == "edit")][0].args | . == ["pr","edit","131","--add-label","loop-triage"]' "$TG/calls.jsonl" >/dev/null \
  && jq -e -s '[.[] | select(.cmd == "gh" and .args[1] == "merge")][0].args | . == ["pr","merge","131","--merge"]' "$TG/calls.jsonl" >/dev/null || fail "수정 PR 라벨·병합 인자"
grep -q '^ci_passed 131$' "$TG/repo/ev" && grep -q '^remove wt-loop-triage-12-[0-9]\{6\} ' "$TG/repo/ev" && grep -q '^create 12 loop-triage-12-[0-9]\{6\}$' "$TG/repo/ev" || fail "수정 PR CI·수습 워크트리 이름·정리: $(cat "$TG/repo/ev")"
rec="$(ls "$TG/repo/.ticket-loop/stops/"*-12.json)"
jq -e '.kind == "post_merge_failed" and .mode == "unattended" and .reason == "#12: post-merge check failed"' "$rec" >/dev/null || fail "무인 수습의 멈춤 기록: $(cat "$rec")"
[[ "$(cat "$TG/repo/prompt.txt")" == "/loop-triage $rec — 무인 루프(ticket-loop.sh)가 멈춘 지점에서 띄운 수습 세션이다."*"PR은 병합하지 마라"*"판정을 ${rec%.json}.verdict.json 에 써라." ]] || fail "수습 프롬프트: $(cat "$TG/repo/prompt.txt")"
[[ "$(ncurl)" == 2 ]] || fail "수습 시작·이어 감 Slack 두 번이 아님: $(ncurl)"
out="$(tslack 0)"; [[ "$out" == ":hammer_and_wrench: *Ticket loop stopped — triage started* · o/r · "*$'\n<https://github.com/o/r/issues/12|#12>: post-merge check failed\n```\n'* ]] && ! grep -qF '<@U1>' <<<"$out" \
  || fail "수습 시작 Slack(아이콘·멘션 없음·로그 꼬리): $out"
grep -qF ':recycle: *Triage fixed it — loop continues*' <<<"$(tslack 1)" || fail "이어 감 Slack: $(tslack 1)"
grep -q 'stopping — #12: post-merge check failed' "$TG/repo/.ticket-loop/loop.log" && grep -q 'triage verdict: resume (project) — 기대값을 새 열에 맞췄다' "$TG/repo/.ticket-loop/loop.log" || fail "수습 로그 줄: $(cat "$TG/repo/.ticket-loop/loop.log")"
# 2) halt: 사유에 붙일 판정 요약, 워크트리는 남기고(todo), 멈춤 기록은 그대로(stop_report 가 다시 쓰지 않는다), Slack 은 시작 한 번(멈춤은 die 가)
tcase KIND=post_merge_failed VERDICT='{"verdict":"halt","category":"needs-human","summary":"운영 DB 접근이 필요하다","fix_pr":null}'
[[ "$(o .rc)" == 1 && "$(o .note)" == " — triage (needs-human): 운영 DB 접근이 필요하다" && "$(o .result)" == "halt (needs-human): 운영 DB 접근이 필요하다" && -f "$(o .rec)" && "$(o .kind)" == post_merge_failed ]] \
  || fail "halt: $(cat "$TG/repo/out.json")"
! grep -q '^remove ' "$TG/repo/ev" && grep -q '^status wt-loop-triage-12-[0-9]* todo 무인 수습: 멈춤' "$TG/repo/ev" && [[ "$(ncurl)" == 1 && -z "$(tcalls)" ]] || fail "halt: 워크트리를 남기고 시작 알림만: $(cat "$TG/repo/ev") / $(tcalls)"
# 3) 진단만 하는 종류(worker_no_pr)는 resume 을 써도 멈춘다
tcase KIND=worker_no_pr VERDICT='{"verdict":"resume","category":"project","summary":"x"}'
[[ "$(o .rc)" == 1 && "$(o .note)" == " — triage (project): x" ]] && grep -q 'worker_no_pr is diagnosis only' "$TG/repo/.ticket-loop/loop.log" || fail "worker_no_pr resume 은 멈춰야 함: $(cat "$TG/repo/out.json")"
# 4) 횟수: 한 실행에 TRIAGE_MAX 번, 같은 멈춤(종류·이슈)에는 한 번
tcase KIND=post_merge_failed VERDICT="$V_FIX" PR_VIEW_JSON="$PRV" AGAIN=ci_failed
[[ "$(o .a_rc)" == 1 && "$(o .a_note)" == " (no triage: 1/1 used in this run)" && "$(grep -c '^create ' "$TG/repo/ev")" == 1 ]] || fail "TRIAGE_MAX: $(cat "$TG/repo/out.json")"
tcase KIND=post_merge_failed VERDICT="$V_FIX" PR_VIEW_JSON="$PRV" AGAIN=post_merge_failed TRIAGE_MAX=2
[[ "$(o .a_rc)" == 1 && "$(o .a_note)" == " (triage already ran for this stop)" ]] || fail "같은 멈춤에 두 번: $(cat "$TG/repo/out.json")"
# 5) 띄우지 않는 경우: LOOP_TRIAGE=0, 잠금 없음, 대상이 아닌 종류(사유에 덧붙일 말 없음, 기록·알림 없음), 기본 브랜치에 스킬 없음
for env in LOOP_TRIAGE=0 LOCK=0 KIND=timeout KIND=usage_limit; do   # usage_limit(#10): 수습 세션도 같은 한도에 걸린다 — 띄우지 않는다
  tcase KIND=post_merge_failed "$env" VERDICT="$V_FIX"
  [[ "$(o .rc)" == 1 && "$(o .note)" == "" && ! -d "$TG/repo/.ticket-loop/stops" && "$(ncurl)" == 0 && ! -e "$TG/repo/ev" ]] || fail "$env: 수습을 띄우면 안 됨: $(cat "$TG/repo/out.json")"
done
tcase KIND=post_merge_failed BASE=noskill VERDICT="$V_FIX"
[[ "$(o .rc)" == 1 && "$(o .note)" == " (no triage: loop-triage skill not on origin/noskill)" && ! -d "$TG/repo/.ticket-loop/stops" ]] || fail "스킬 없는 기본 브랜치: $(cat "$TG/repo/out.json")"
# 6) 판정 없이 끝남(idle 연속) · 시간 초과 · 세션이 뜨지 않음(백엔드의 die 가 루프를 죽이지 않고 원래 사유가 남는다)
tcase KIND=post_merge_failed
[[ "$(o .rc)" == 1 && "$(o .note)" == " — triage: the session stopped without a verdict (session worktree $TG/repo/tw/"* && "$(o .result)" == "no verdict: the session stopped without a verdict" ]] \
  && grep -q 'triage session idle, no verdict (3/3)' "$TG/repo/.ticket-loop/loop.log" && grep -q '^status wt-.* todo 무인 수습: 판정 없이 끝남' "$TG/repo/ev" || fail "판정 없음: $(cat "$TG/repo/out.json")"
tcase KIND=post_merge_failed TRIAGE_TIMEOUT_SEC=0
[[ "$(o .note)" == " — triage: timed out after 0m (session worktree "* ]] || fail "시간 초과: $(o .note)"
tcase KIND=post_merge_failed SPAWN_FAIL=1 VERDICT="$V_FIX"
# 띄우지 못한 이유(백엔드의 die 문장)는 사유에도 싣는다(#63 — cmux 앱이 멈춘 사이라면 수습 세션이 루프 밖에서 돌 수 있다는 안내가 그 안에 있다)
[[ "$(o .rc)" == 1 && "$(o .note)" == " (triage session did not start: fake create failed)" ]] && grep -q 'triage session did not start — fake create failed' "$TG/repo/.ticket-loop/loop.log" \
  && [[ "$(ncurl)" == 1 && -z "$(tcalls)" ]] || fail "세션이 안 뜸: 원래 사유로 멈춰야 함(멈춤 보고는 die 가 한 번): $(cat "$TG/repo/out.json") / $(tcalls)"
# 6b) #10: 수습 세션 자체가 사용량 한도에 걸리면(idle + 한도 문구 화면) strike 없이 "판정 없이 멈춤"이 아니라 usage_limit 로 끝낸다 — STOP_KIND 가
#     usage_limit 이고 사유에 그 줄이 있다. 같은 화면이라도 USAGE_LIMIT_REGEX 가 비어 있으면(codex) 전처럼 idle 세 번
#     정규식은 스크립트의 claude 프리셋을 bash 로 평가한 값이다 — 프리셋이 바뀌면 이 검사들도 새 값으로 돈다(#52: 옛 값을 적어 두어 프리셋을 시험하지
#     않았다). 소스의 글자를 sed 로 뽑던 것은 bash 가 기본값을 첫 } 에서 끊어 깨진 실제 값을 시험하지 못했다(#57)
CLAUDE_UL_RE="$(USAGE_LIMIT_REGEX= preset claude | sed -n 5p)"
[[ -n "$CLAUDE_UL_RE" ]] || fail "claude 프리셋의 USAGE_LIMIT_REGEX 를 읽지 못함"
CLAUDE_BG_RE="$(BACKGROUND_WAIT_REGEX= preset claude | sed -n 7p)"
[[ -n "$CLAUDE_BG_RE" ]] || fail "claude 프리셋의 BACKGROUND_WAIT_REGEX 를 읽지 못함"
LIMIT_SCREEN=$'│ > /loop-triage …\n│\n│  You\'ve reached your Fable limit · resets 3pm (Asia/Seoul)\n│'
tcase KIND=ci_failed PR=34 SCREEN="$LIMIT_SCREEN" USAGE_LIMIT_REGEX="$CLAUDE_UL_RE"
[[ "$(o .rc)" == 1 && "$(o .kind)" == usage_limit && "$(o .note)" == " — triage: triage session hit the usage limit: You've reached your Fable limit · resets 3pm (Asia/Seoul) (session worktree $TG/repo/tw/"* \
  && "$(o .result)" == "no verdict: triage session hit the usage limit: You've reached your Fable limit · resets 3pm (Asia/Seoul)" ]] \
  && ! grep -q 'triage session idle, no verdict' "$TG/repo/.ticket-loop/loop.log" && grep -q 'triage: triage session hit the usage limit' "$TG/repo/.ticket-loop/loop.log" \
  && grep -q '^status wt-.* todo 무인 수습: 판정 없이 끝남' "$TG/repo/ev" || fail "수습 세션의 사용량 한도: $(cat "$TG/repo/out.json") / $(cat "$TG/repo/.ticket-loop/loop.log")"
# #52 실측: 2026-11 Claude Code 문구(문장 첫머리 대문자 "Usage limit reached")도 수습 세션에서 usage_limit 로 끝난다
tcase KIND=ci_failed PR=34 SCREEN=$'│ > /loop-triage …\n│\n  ⚠ Usage limit reached · limit resets 10am\n    Continuing automatically at 10am · Esc to cancel' USAGE_LIMIT_REGEX="$CLAUDE_UL_RE"
[[ "$(o .rc)" == 1 && "$(o .kind)" == usage_limit && "$(o .result)" == "no verdict: triage session hit the usage limit: ⚠ Usage limit reached · limit resets 10am" ]] \
  && ! grep -q 'triage session idle, no verdict' "$TG/repo/.ticket-loop/loop.log" || fail "수습 세션의 사용량 한도(#52 문구): $(cat "$TG/repo/out.json")"
tcase KIND=ci_failed PR=34 SCREEN="$LIMIT_SCREEN"
[[ "$(o .rc)" == 1 && "$(o .kind)" == ci_failed && "$(o .result)" == "no verdict: the session stopped without a verdict" ]] && grep -q 'triage session idle, no verdict (3/3)' "$TG/repo/.ticket-loop/loop.log" \
  || fail "USAGE_LIMIT_REGEX 가 비었는데 한도로 읽음: $(cat "$TG/repo/out.json")"
# 7) 수정 PR 이 CI 실패·기본 브랜치가 아닌 곳으로 감·병합 실패 → 멈춘다(병합하지 않는다)
tcase KIND=post_merge_failed VERDICT="$V_FIX" PR_VIEW_JSON="$PRV" CI_PASS=0
[[ "$(o .rc)" == 1 && "$(o .note)" == " — triage (project): 기대값을 새 열에 맞췄다 (fix PR #131: CI failed — gh pr checks 131)" && "$(tcalls)" == "pr view,label create,pr edit" ]] || fail "수정 PR CI 실패: $(o .note) / $(tcalls)"
tcase KIND=post_merge_failed VERDICT="$V_FIX" PR_VIEW_JSON='{"state":"OPEN","baseRefName":"dev","headRefName":"x"}'
[[ "$(o .rc)" == 1 && "$(o .note)" == *"(fix PR #131 is not an open PR into main: OPEN, base dev)" && "$(tcalls)" == "pr view" ]] || fail "기본 브랜치가 아닌 수정 PR: $(o .note) / $(tcalls)"
tcase KIND=post_merge_failed VERDICT="$V_FIX" PR_VIEW_JSON="$PRV" MERGE_RC=1
[[ "$(o .rc)" == 1 && "$(o .note)" == *"(fix PR #131: merge failed)" && "$(o .fix)" == "" ]] || fail "수정 PR 병합 실패: $(o .note)"
# 8) CI 실패 → 티켓 PR 브랜치에 push 로 resume(병합할 PR 없음). 티켓 PR 번호를 fix_pr 로 적어도 push 로 본다
tcase KIND=ci_failed PR=34 VERDICT='{"verdict":"resume","category":"project","summary":"번들 천장을 근거와 함께 올렸다","fix_pr":null,"pushed_to_pr":true}'
[[ "$(o .rc)" == 0 && "$(o .result)" == "resumed (project, pushed to PR #34): 번들 천장을 근거와 함께 올렸다" && "$(tcalls)" == "issue comment" ]] || fail "PR 브랜치 push resume: $(o .result) / $(tcalls)"
tcase KIND=ci_failed PR=34 VERDICT='{"verdict":"resume","category":"flake","summary":"러너 오류 — 실패한 job 을 다시 돌렸다","fix_pr":34}'
[[ "$(o .rc)" == 0 && "$(o .result)" == "resumed (flake, pushed to PR #34): "* && "$(tcalls)" == "issue comment" ]] || fail "fix_pr 가 티켓 PR 이면 push 로: $(o .result) / $(tcalls)"
tcase KIND=post_merge_failed VERDICT='{"verdict":"resume","category":"flake","summary":"세 번 다시 돌려 모두 통과"}'
[[ "$(o .rc)" == 0 && "$(o .result)" == "resumed (flake, no code change): 세 번 다시 돌려 모두 통과" && "$(o .fix)" == "" ]] || fail "코드 변경 없는 resume: $(o .result)"
# 8b) 준비 실패의 수정 PR 병합이 티켓 이슈를 닫으면(병합 커밋의 닫기 키워드) 다시 연다. 열려 있으면 다섯 번 보고 그대로 둔다.
#     병합 뒤 검증 실패는 이슈가 원래 닫혀 있으므로 보지 않는다(1번 케이스의 호출 순서에 issue view 가 없다)
tcase KIND=setup_failed REASON="#12: WORKTREE_SETUP_CMD failed" VERDICT="$V_FIX" PR_VIEW_JSON="$PRV" ISSUE_STATE=CLOSED
[[ "$(o .rc)" == 0 && "$(tcalls)" == "pr view,label create,pr edit,pr merge,issue view,issue reopen,issue comment" ]] || fail "수정 PR 이 닫은 이슈를 다시 열지 않음: $(o .rc) / $(tcalls)"
jq -e -s '[.[] | select(.cmd == "gh" and .args[1] == "reopen")][0].args | .[2] == "12" and .[3] == "--comment" and (.[4] | test("수정 PR #131"))' "$TG/calls.jsonl" >/dev/null \
  && grep -q 'merging fix PR #131 closed the issue — reopening it' "$TG/repo/.ticket-loop/loop.log" || fail "다시 열기 인자·로그: $(cat "$TG/repo/.ticket-loop/loop.log")"
tcase KIND=setup_failed REASON="#12: WORKTREE_SETUP_CMD failed" VERDICT="$V_FIX" PR_VIEW_JSON="$PRV"
[[ "$(o .rc)" == 0 && "$(tcalls)" == "pr view,label create,pr edit,pr merge,issue view,issue view,issue view,issue view,issue view,issue comment" ]] || fail "열린 이슈를 다시 열거나 덜 지켜봄: $(tcalls)"
# 9) 루프 버그: 키트 버그 보고서 경로를 사유에 붙인다
tcase KIND=post_merge_failed VERDICT='{"verdict":"halt","category":"loop-bug","summary":"로그 경로 계산이 틀렸다","kit_bug_report":"/r/.ticket-loop/stops/1.kit-bug.md"}'
[[ "$(o .note)" == " — triage (loop-bug): 로그 경로 계산이 틀렸다 · kit bug report /r/.ticket-loop/stops/1.kit-bug.md" ]] || fail "키트 버그 보고서: $(o .note)"
echo "ok  무인 수습(띄우기·판정·수정 PR 병합·push·횟수·띄우지 않는 경우·판정 없음·시간 초과·기동 실패)"

# 워크트리 준비 실패(setup_failed): 실제 git 으로 loop_worktree_add 를 부른다. 수습이 고쳐(origin 에 커밋) 이어 가면 워크트리를 기본 브랜치로
# 당겨 준비를 다시 돌리고, 수습이 멈추면 사유에 판정을 붙여 die. 수습 세션 자신의 워크트리(이름이 다름)는 준비가 실패해도 띄운다
SW="$TG/setup"; mkdir -p "$SW"
git clone -q "$TG/origin.git" "$SW/repo" 2>/dev/null; git clone -q "$TG/origin.git" "$SW/fixer" 2>/dev/null
{ sed -n '/^loop_worktree_add() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh"; sed -n '/^bg_wait() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh"; } > "$SW/fn.sh"
grep -q '^loop_worktree_add() ' "$SW/fn.sh" || fail "loop_worktree_add 를 찾지 못함"
setup_case() {  # $1 TRIAGE_OK(1|0), $2 이름(비우면 기본) → 출력
  rm -rf "$SW/wts"; git -C "$SW/repo" worktree prune
  (cd "$SW/repo" && FN="$SW/fn.sh" SW="$SW" TRIAGE_OK="$1" NAME="${2:-}" bash -c '
    set -euo pipefail
    ROOT="$PWD"; MAIN_WT="$PWD"; BASE_BRANCH=main; BRANCH_PREFIX=issue-; WORKTREE_DIR="$SW/wts"; WORKTREE_SETUP_CMD="test -f fixed"
    log() { case "$1" in title|step|ok|warn|err) shift ;; esac; echo "LOG $*"; }; die() { echo "DIE $*"; exit 1; }
    tri_calls=0
    triage() {   # 진짜처럼 같은 멈춤에는 한 번만 — 두 번째는 1(이어 간 뒤에도 준비가 실패하면 루프는 멈춰야 한다)
      echo "TRIAGE $1|$2"; tri_calls=$((tri_calls + 1))
      [[ $tri_calls -eq 1 ]] || { TRIAGE_NOTE=" (triage already ran for this stop)"; return 1; }
      [[ "$TRIAGE_OK" == 1 ]] || { TRIAGE_NOTE=" — triage (environment): 레지스트리 장애"; return 1; }
      (cd "$SW/fixer" && git pull -q origin main 2>/dev/null; touch fixed; git add fixed; git -c user.name=t -c user.email=t@t commit -qm fix; git push -q origin HEAD:main 2>/dev/null)
      git -C "$ROOT" fetch -q origin main; return 0
    }
    source "$FN"
    git fetch -q origin main
    loop_worktree_add 12 ${NAME:+"$NAME"}
    echo "WT_PATH=$WT_PATH WT_BRANCH=$WT_BRANCH"' 2>&1) || true
}
out="$(setup_case 1)"
grep -q "^TRIAGE setup_failed|#12: WORKTREE_SETUP_CMD failed ($SW/wts/issue-12)$" <<<"$out" && grep -q '^LOG #12: worktree setup again after triage' <<<"$out" \
  && grep -q "^WT_PATH=$SW/wts/issue-12 WT_BRANCH=issue-12$" <<<"$out" && [[ -f "$SW/wts/issue-12/fixed" && "$(grep -c '^TRIAGE' <<<"$out")" == 1 ]] || fail "준비 실패 → 수습 → 당겨서 다시 준비: $out"
git -C "$SW/fixer" reset -q --hard HEAD~1 && git -C "$SW/fixer" push -qf origin HEAD:main 2>/dev/null; git -C "$SW/repo" fetch -q origin main
out="$(setup_case 0)"
grep -q "^DIE #12: WORKTREE_SETUP_CMD failed ($SW/wts/issue-12) — triage (environment): 레지스트리 장애$" <<<"$out" || fail "준비 실패 → 수습 halt 면 판정을 붙여 die: $out"
out="$(setup_case 1 loop-triage-12-154317)"
! grep -q '^TRIAGE' <<<"$out" && grep -q 'WORKTREE_SETUP_CMD failed .* — starting the session anyway' <<<"$out" && grep -q '^WT_PATH=.*/loop-triage-12-154317 WT_BRANCH=loop-triage-12-154317$' <<<"$out" \
  || fail "수습 세션의 워크트리는 준비가 실패해도 띄우고 수습을 다시 부르지 않아야 함: $out"
echo "ok  워크트리 준비 실패 → 수습 → 기본 브랜치로 당겨 다시 준비"

# 연결: 네 자리가 die 대신 triage 를 부르고(CI 실패·충돌·수리 뒤 새 커밋 없음은 같은 고리의 처음부터), 병합 뒤 검증은 다른 로그 이름으로
# 다시 돌린다. 티켓마다 멈춤 종류·기록·수습 결과를 비운다
SCRIPT="$KIT/files/scripts/ticket-loop.sh"
grep -qF 'triage worker_no_pr "$reason" || true' "$SCRIPT" && [[ "$(grep -cF 'STOP_KIND=ci_failed; triage ci_failed "$reason" && continue' "$SCRIPT")" == 3 ]] \
  && grep -qF 'if triage post_merge_failed "$reason"; then' "$SCRIPT" && grep -qF 'run_post_merge "${n}" -after-triage' "$SCRIPT" \
  && grep -qF 'triage setup_failed "$reason" || die "${reason}${TRIAGE_NOTE}"' "$SCRIPT" && grep -qF 'STOP_KIND=""; STOP_RECORD=""; TRIAGE_RESULT=""' "$SCRIPT" \
  || fail "무인 수습을 부르는 자리(네 종류)나 티켓마다 비우는 줄이 없음"
PMD="$(cd "$T" && pwd -P)/postmerge"   # 위 병합 뒤 검증 검사의 저장소($P 는 그 뒤 다른 검사가 다시 쓴다)
out="$(cd "$PMD/repo" && POST_MERGE_CMD='exit 0' LOG_FILE=.ticket-loop/loop-0101.log POST_MERGE_WORKTREE="$PMD/wt" FN="$PMD/fn.sh" bash -c '
  set -euo pipefail
  ROOT="$(git rev-parse --show-toplevel)"; MAIN_WT="$ROOT"; OWNER_REPO=o/r; BASE_BRANCH=main; POST_MERGE_COPY=""; POST_MERGE_KEEP=""; POST_MERGE_PORT=""; PORT_WAIT_SEC=0; POST_MERGE_RETRY_CMD=""
  log() { shift; echo "$*"; }; dim_lines() { cat; }; fmt_epoch() { echo "$1"; }
  source "$FN"; LOG_FILE="$(abs_path "$LOG_FILE")"
  run_post_merge 7 -after-triage; echo "POST_MERGE_LOG=$POST_MERGE_LOG POST_MERGE_WT=$POST_MERGE_WT"' 2>&1)" || fail "수습 뒤 병합 뒤 검증 실패: $out"
grep -q "^POST_MERGE_LOG=$PMD/repo/.ticket-loop/post-merge-7-after-triage.log POST_MERGE_WT=$PMD/wt$" <<<"$out" || fail "수습 뒤 병합 뒤 검증이 앞 실행 로그를 덮지 않는 이름이 아님: $out"
echo "ok  무인 수습 연결(네 자리·수습 뒤 검증 로그 이름)"

# idle 오판 수: wait_for_pr 는 서브셸(bg_wait)에서 돌아 변수로 세면 부모에 남지 않았다(0.8.9 까지 요약·기록이 늘 0).
# 진짜 wait_for_pr 를 bg_wait 로 돌려 부모의 idle_fp_count 를 본다. 0.9.2 부터 오판은 일하던 워커를 idle 로 본 것만이다 —
# idle 뒤 다시 보니 PR 이 열려 있어도 PR 이 idle 보다 먼저 열렸으면 일을 마친 워커(세지 않음), 나중이면 오판. PR 없이 센 idle 뒤에
# 워커가 다시 일하면(화면이 바뀜·idle 이 풀림·PR 을 엶) 그 idle 들이 오판이고, idle 세 번으로 멈추면 그 연속 idle 은 오판이 아니다
W="$T/idlefp"; mkdir -p "$W"
for f in wait_for_pr idle_fp_add bg_wait pr_settle repair session_active_recently session_log_newest wait_for_verdict; do
  sed -n "/^${f}() {/,/^}/p" "$KIT/files/scripts/ticket-loop.sh" >> "$W/fn.sh"
  grep -q "^${f}() " "$W/fn.sh" || fail "${f} 를 찾지 못함"
done
sed -n '/^idle_fp_count() /p; /^ci_run_sec() {/,/^}/p; /^claude_project_dir() /p; /^terminal_lost_note() /p; /^fmt_dur() /p; /^fmt_epoch() /p' "$KIT/files/scripts/ticket-loop.sh" >> "$W/fn.sh"
grep -q '^idle_fp_count() ' "$W/fn.sh" && grep -q '^ci_run_sec() ' "$W/fn.sh" && grep -q '^claude_project_dir() ' "$W/fn.sh" && grep -q '^terminal_lost_note() ' "$W/fn.sh" && grep -q '^fmt_dur() ' "$W/fn.sh" \
  && grep -q '^fmt_epoch() ' "$W/fn.sh" || fail "idle_fp_count·ci_run_sec·claude_project_dir·terminal_lost_note·fmt_dur·fmt_epoch 를 찾지 못함"
echo 'reach_reset() { :; }   # 백엔드 절의 것 — 이 검사들은 응답 없음 상태를 쓰지 않는다(터미널 끊김 사유 검사는 백엔드 절을 덧씌운다)' >> "$W/fn.sh"
sed -n '/^# ----- 화면 분류 -----/,/^# ----- 화면 분류 끝 -----/p' "$KIT/files/scripts/ticket-loop.sh" >> "$W/fn.sh"   # 세 대기가 부르는 screen_check(#10)
grep -q '^screen_kind() {' "$W/fn.sh" && grep -q '^screen_check() {' "$W/fn.sh" && grep -q '^screen_stop_check() {' "$W/fn.sh" || fail "화면 분류 블록을 찾지 못함"
# $1 open_pr_for 가 PR 을 돌려줄 호출 번호들, $2 PR 생성 시각(지금 기준 초, 빈 값이면 못 읽음), $3 terminal_idle 이 "일하는 중"(1)을 돌려줄
# 호출 번호들, $4 화면이 바뀌는 terminal_tail 호출 번호들 → "종료 코드|PR|오판 수"
idlefp_case() {
  (cd "$W" && PR_AT="$1" CREATED="$2" BUSY_AT="${3:-}" TAIL_NEW="${4:-}" CNT="$W/cnt" ICNT="$W/icnt" TCNT="$W/tcnt" bash -c '
    set -euo pipefail
    echo 0 > "$CNT"; echo 0 > "$ICNT"; echo 0 > "$TCNT"
    bump() { local c; c=$(( $(cat "$1") + 1 )); echo "$c" > "$1"; echo "$c"; }
    log() { :; }; idle_wait_ms() { echo 1; }
    terminal_idle() { local c; c="$(bump "$ICNT")"; [[ " $BUSY_AT " != *" $c "* ]] || return 1; return 0; }
    terminal_tail() { local c v=0 k; c="$(bump "$TCNT")"; for k in $TAIL_NEW; do [[ $k -gt $c ]] || v=$((v + 1)); done; echo "screen$v"; }
    open_pr_for() { local c; c="$(bump "$CNT")"; [[ " $PR_AT " != *" $c "* ]] || echo 77; }
    pr_created_epoch() { [[ -z "$CREATED" ]] || echo $(( $(date +%s) + CREATED )); }
    PROGRESS_SEC=0; IDLE_WAIT_MS=1; STARTUP_GRACE_SEC=0; IDLE_RECHECK_SEC=0; IDLE_STRIKES=3
    source fn.sh
    pr_settle() { :; }   # fn.sh 의 진짜 것을 덮는다(아래에서 따로 본다)
    IDLE_FP_FILE="$(mktemp)"; rc=0
    bg_wait wait_for_pr 7 h $(( $(date +%s) + 60 )) > out || rc=$?
    echo "$rc|$(cat out)|$(idle_fp_count)"; rm -f "$IDLE_FP_FILE"')
}
out="$(idlefp_case "2 3" -100)"; [[ "$out" == "0|77|0" ]] || fail "PR 을 연 뒤 idle(일을 마친 워커)을 오판으로 셈: $out (기대 0|77|0)"
out="$(idlefp_case "2 3" 100)"; [[ "$out" == "0|77|1" ]] || fail "idle 을 잡은 뒤 열린 PR(일하던 워커): $out (기대 0|77|1)"
out="$(idlefp_case "2 3" "")"; [[ "$out" == "0|77|0" ]] || fail "PR 생성 시각을 못 읽으면 세지 않아야: $out (기대 0|77|0)"
out="$(idlefp_case "2" 100)"; [[ "$out" == "1||1" ]] || fail "오판 한 번 뒤 PR 없이 멈춘 경우: $out (기대 1||1)"
out="$(idlefp_case "" 0)"; [[ "$out" == "1||0" ]] || fail "idle 세 번으로 멈춘 연속 idle 을 오판으로 셈: $out (기대 1||0)"
out="$(idlefp_case "3" 0)"; [[ "$out" == "0|77|1" ]] || fail "PR 없이 센 idle 한 번 뒤 PR: $out (기대 0|77|1)"
out="$(idlefp_case "" 0 "" "2")"; [[ "$out" == "1||1" ]] || fail "idle 뒤 화면이 바뀐 경우: $out (기대 1||1)"
out="$(idlefp_case "4" 0 "2")"; [[ "$out" == "0|77|1" ]] || fail "idle 뒤 다시 일함(idle 풀림) 다음 PR: $out (기대 0|77|1)"
[[ "$(cd "$W" && bash -c 'source fn.sh; IDLE_FP_FILE=; idle_fp_count; IDLE_FP_FILE=/nonexistent; idle_fp_count')" == $'0\n0' ]] || fail "idle_fp_count: 파일이 없으면 0"
! grep -q 'IDLE_FALSE_POSITIVES' "$KIT/files/scripts/ticket-loop.sh" || fail "부모에 남지 않는 변수 IDLE_FALSE_POSITIVES 를 아직 쓴다"
grep -q 'idle false positives $(idle_fp_count)' "$KIT/files/scripts/ticket-loop.sh" && grep -q -- '--argjson idle "$(idle_fp_count)"' "$KIT/files/scripts/ticket-loop.sh" || fail "요약 줄·기록이 idle_fp_count 를 쓰지 않음"
echo "ok  idle 오판 수(일하던 워커를 idle 로 본 것만)가 서브셸(bg_wait)을 넘어 요약·기록에 남음"

# PR 을 찾은 뒤의 정리 대기(pr_settle): 이슈에 IN_REVIEW_LABEL 이 붙었으면 idle 을 기다리지 않고, idle 이면 바로, 둘 다 아니면
# PR_SETTLE_SEC 에서 넘어간다(0.9.1 까지는 idle 하나만 10분 — cmux lifecycle 이 비면 10분을 다 썼다)
settle_case() {  # $1 라벨 있음(1/0), $2 terminal_idle 종료 코드 → "idle 호출 수|경고 줄 수"
  (cd "$W" && HAS="$1" IRC="$2" bash -c '
    set -euo pipefail
    n_idle=0; warns=0
    issue_has_label() { [[ "$1" == 7 && "$2" == in-review && "$HAS" == 1 ]]; }
    terminal_idle() { n_idle=$((n_idle + 1)); return "$IRC"; }
    log() { [[ "$1" != warn ]] || warns=$((warns + 1)); }
    IN_REVIEW_LABEL=in-review; PR_SETTLE_SEC=0
    source fn.sh
    pr_settle 7 h; echo "$n_idle|$warns"')
}
[[ "$(settle_case 1 1)" == "0|0" ]] || fail "pr_settle: 라벨이 있는데 idle 을 기다림: $(settle_case 1 1)"
[[ "$(settle_case 0 0)" == "1|0" ]] || fail "pr_settle: idle 인데 넘어가지 않음: $(settle_case 0 0)"
[[ "$(settle_case 0 3)" == "1|0" ]] || fail "pr_settle: 터미널에 닿지 못하는데 기다림: $(settle_case 0 3)"
[[ "$(settle_case 0 1)" == "1|1" ]] || fail "pr_settle: 라벨도 idle 도 없으면 상한에서 한 줄 남기고 넘어가야: $(settle_case 0 1)"
! grep -q 'terminal_idle "${handle}" "$IDLE_WAIT_MS"' "$KIT/files/scripts/ticket-loop.sh" || fail "PR 뒤에 아직 idle 을 IDLE_WAIT_MS(10분)까지 기다린다"
echo "ok  PR 뒤 정리 대기(라벨·idle·상한)"

# CI 소요는 GitHub 체크 시각으로: 가장 이른 시작 → 가장 늦은 끝. 시작 전 체크(0001-…)·빈 출력은 빼고, 못 읽으면 빈 값
mkdir -p "$W/bin"
cat > "$W/bin/gh" <<'GH'
#!/usr/bin/env bash
[[ "$1 $2" == "pr checks" ]] || exit 1
printf '%s' "${CHECKS_JSON:-}"; exit "${CHECKS_RC:-0}"
GH
chmod +x "$W/bin/gh"
ci_case() { (cd "$W" && PATH="$W/bin:$PATH" CHECKS_JSON="$1" CHECKS_RC="${2:-0}" bash -c 'set -euo pipefail; source fn.sh; v="$(ci_run_sec 162)"; echo "[$v]"'); }
J='[{"startedAt":"2026-10-16T22:09:12Z","completedAt":"2026-10-16T22:10:17Z"},{"startedAt":"2026-10-16T22:09:12Z","completedAt":"2026-10-16T22:13:17Z"},{"startedAt":"2026-10-16T22:09:11Z","completedAt":"2026-10-16T22:10:50Z"}]'
[[ "$(ci_case "$J")" == "[246]" ]] || fail "ci_run_sec: rental-portal PR #162 의 체크 시각에서 246초가 아님: $(ci_case "$J")"
[[ "$(ci_case "$J" 8)" == "[246]" ]] || fail "ci_run_sec: gh 가 비0 으로 끝나도 출력은 읽어야: $(ci_case "$J" 8)"
[[ "$(ci_case '[{"startedAt":"0001-01-01T00:00:00Z","completedAt":"0001-01-01T00:00:00Z"},{"startedAt":"2026-10-16T22:09:11.5Z","completedAt":"2026-10-16T22:10:50Z"}]')" == "[99]" ]] \
  || fail "ci_run_sec: 시작 전 체크나 소수 초를 다루지 못함"
[[ "$(ci_case '')" == "[]" && "$(ci_case '[]')" == "[]" && "$(ci_case 'not json')" == "[]" ]] || fail "ci_run_sec: 못 읽으면 빈 값이어야"
grep -qF 'ci_sec="$(ci_run_sec "${pr}")"; [[ -n "$ci_sec" ]] || ci_sec=$(( $(date +%s) - ci_started ))' "$KIT/files/scripts/ticket-loop.sh" || fail "CI 통과 뒤 ci_run_sec 를 쓰지 않거나 못 읽을 때 루프가 잰 값으로 돌아가지 않음"
echo "ok  CI 소요(GitHub 체크 시각)"

# 병합 재시도(이슈 #7): GitHub 일시 장애(5xx·네트워크·"Base branch was modified")만 GH_TRIES 번까지 다시 하고, 실패할 때마다 먼저
# 이미 병합됐는지 본다. 브랜치 보호 같은 거절은 바로 1 — 사람에게 넘기는 자리다
MG="$T/merge"; mkdir -p "$MG/bin"
sed -n '/^GH_TRANSIENT_RE=/p; /^merge_pr() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$MG/fn.sh"
grep -q '^merge_pr() ' "$MG/fn.sh" && grep -q '^GH_TRANSIENT_RE=' "$MG/fn.sh" || fail "merge_pr 를 찾지 못함"
cat > "$MG/bin/gh" <<'GH'
#!/usr/bin/env bash
nth() { local i="$1" f="$2" l; l="$(sed -n "${i}p" "$f")"; [[ -n "$l" ]] || l="$(tail -n1 "$f")"; printf '%s' "$l"; }   # 넘치면 마지막 줄
case "$1 $2" in
  "pr merge") c=$(( $(cat "$MG/mc") + 1 )); echo "$c" > "$MG/mc"; echo "$*" >> "$MG/args"
              l="$(nth "$c" "$MG/merges")"; [[ "$l" == ok ]] && exit 0; printf '%s\n' "$l" >&2; exit 1 ;;
  "pr view") c=$(( $(cat "$MG/vc") + 1 )); echo "$c" > "$MG/vc"; nth "$c" "$MG/states"; echo ;;
  *) exit 1 ;;
esac
GH
chmod +x "$MG/bin/gh"
merge_case() {  # $1 pr view 가 차례로 낼 state(공백으로 가름), 나머지: gh pr merge 가 차례로 낼 결과(ok 또는 오류 문구) — 둘 다 마지막 값이 이어짐
                # → "종료 코드|병합 호출 수|경고 수" (MERGE_ERR 는 $MG/err)
  tr ' ' '\n' <<<"$1" > "$MG/states"; shift; printf '%s\n' "$@" > "$MG/merges"; echo 0 > "$MG/mc"; echo 0 > "$MG/vc"; : > "$MG/args"
  (cd "$MG" && PATH="$MG/bin:$PATH" MG="$MG" bash -c '
    set -euo pipefail
    warns=0; log() { [[ "$1" != warn ]] || warns=$((warns + 1)); }; dim_lines() { cat >/dev/null; }
    MERGE_METHOD=squash; GH_TRIES=3; GH_RETRY_SEC=0
    source fn.sh
    rc=0; merge_pr 77 || rc=$?
    printf "%s" "$MERGE_ERR" > "$MG/err"; echo "$rc|$(cat "$MG/mc")|$warns"')
}
E502='non-200 OK status code: 502 Bad Gateway body: "bad gateway\n"'
[[ "$(merge_case OPEN ok)" == "0|1|0" && "$(cat "$MG/args")" == "pr merge 77 --squash" ]] || fail "merge_pr: 한 번에 병합되는 경우: $(merge_case OPEN ok) / $(cat "$MG/args")"
[[ "$(merge_case OPEN "$E502" ok)" == "0|2|1" ]] || fail "merge_pr: 502 한 번 뒤 다시 해 병합하지 않음(#7): $(merge_case OPEN "$E502" ok)"
[[ "$(merge_case OPEN "$E502")" == "1|3|2" && "$(cat "$MG/err")" == "$E502" ]] || fail "merge_pr: 502 가 이어지면 GH_TRIES 번 뒤 1 이어야: $(merge_case OPEN "$E502") / $(cat "$MG/err")"
[[ "$(merge_case MERGED "$E502")" == "0|1|1" ]] || fail "merge_pr: 502 를 받았지만 병합된 PR 을 다시 병합하려 함: $(merge_case MERGED "$E502")"
[[ "$(merge_case "OPEN MERGED" "$E502" "X Pull request #77 was already merged")" == "0|2|2" ]] || fail "merge_pr: 다시 해 보니 이미 병합됨을 성공으로 보지 않음"
[[ "$(merge_case OPEN "HTTP 503: Service Unavailable (https://api.github.com/graphql)" "dial tcp: lookup api.github.com: no such host" ok)" == "0|3|2" ]] \
  || fail "merge_pr: REST 5xx·네트워크 오류를 일시 장애로 보지 않음"
[[ "$(merge_case OPEN "GraphQL: Base branch was modified. Review and try the merge again. (mergePullRequest)" ok)" == "0|2|1" ]] || fail "merge_pr: Base branch was modified 를 다시 하지 않음"
P='X Pull request #77 is not mergeable: the base branch policy prohibits the merge.'
[[ "$(merge_case OPEN "$P" ok)" == "1|1|0" && "$(cat "$MG/err")" == "$P" ]] || fail "merge_pr: 브랜치 보호 거절을 다시 함: $(merge_case OPEN "$P" ok)"
SCRIPT="$KIT/files/scripts/ticket-loop.sh"
[[ "$(grep -c 'gh pr merge "' "$SCRIPT")" == 1 ]] && grep -qF 'if ! merge_pr "${pr}"; then' "$SCRIPT" && grep -A1 -F 'if ! merge_pr "${pr}"; then' "$SCRIPT" | grep -q 'STOP_KIND=merge_failed$' \
  && grep -qF 'merge_pr "$pr" || { TRIAGE_NOTE=' "$SCRIPT" || fail "티켓 PR·수습 수정 PR 병합이 merge_pr 를 거치지 않거나 멈춤 종류가 merge_failed 가 아님"
echo "ok  병합 재시도(일시 장애만, 이미 병합됨은 성공, 브랜치 보호 거절은 바로 멈춤)"

# gh 읽기 재시도: 루프의 gh 를 감싼 함수가 읽기 호출만 일시 장애에 다시 하고, 쓰기·--watch·필드 있는 api(POST)·mutation 은 한 번만
# 부른다. 출력·종료 코드는 그대로 넘기고 다 실패하면 마지막 오류를 stderr 로 낸다. 함수는 도구 검사(command -v gh) 뒤에 있어야 한다
GW="$T/ghwrap"; mkdir -p "$GW/bin"
sed -n '/^GH_TRANSIENT_RE=/p; /^gh_read_only() {/,/^}/p; /^gh() {/,/^}/p' "$SCRIPT" > "$GW/fn.sh"
grep -q '^gh() {' "$GW/fn.sh" && grep -q '^gh_read_only() {' "$GW/fn.sh" && grep -q '^GH_TRANSIENT_RE=' "$GW/fn.sh" || fail "gh 감싸기 함수를 찾지 못함"
cat > "$GW/bin/gh" <<'GH'
#!/usr/bin/env bash
c=$(( $(cat "$GW/c") + 1 )); echo "$c" > "$GW/c"
if [[ $c -le $FAILS ]]; then printf '%s\n' "$MSG" >&2; exit 1; fi
printf 'out %s\n' "$*"; exit "$RC"
GH
chmod +x "$GW/bin/gh"
ghw_case() {  # $1 처음 실패할 횟수, $2 그 오류 문구, $3 성공 때 종료 코드, 나머지: gh 인자 → "종료 코드|호출 수|경고 수|stdout" (stderr 는 $GW/err)
  local fails="$1" msg="$2" rc="$3"; shift 3; echo 0 > "$GW/c"; : > "$GW/warns"
  (cd "$GW" && PATH="$GW/bin:$PATH" GW="$GW" FAILS="$fails" MSG="$msg" RC="$rc" bash -c '
    set -euo pipefail
    log() { [[ "$1" != warn ]] || echo x >> "$GW/warns"; }
    GH_TRIES=3; GH_RETRY_SEC=0
    source fn.sh
    rc=0; out="$(gh "$@" 2>"$GW/err")" || rc=$?
    echo "$rc|$(cat "$GW/c")|$(grep -c x "$GW/warns" || true)|$out"' _ "$@")
}
[[ "$(ghw_case 1 "$E502" 0 pr view 7 --json state)" == "0|2|1|out pr view 7 --json state" ]] || fail "gh: 읽기가 502 한 번 뒤 다시 하지 않음: $(ghw_case 1 "$E502" 0 pr view 7 --json state)"
[[ "$(ghw_case 5 "$E502" 0 pr view 7)" == "1|3|2|" ]] && grep -qF '502 Bad Gateway' "$GW/err" || fail "gh: 502 가 이어지면 GH_TRIES 번 뒤 오류를 내야: $(ghw_case 5 "$E502" 0 pr view 7) / $(cat "$GW/err")"
[[ "$(ghw_case 1 "gh: Bad Gateway (HTTP 502)" 0 api repos/o/r/issues/1 --jq .title)" == "0|2|1|out api repos/o/r/issues/1 --jq .title" ]] || fail "gh: GET api 를 다시 하지 않음"
[[ "$(ghw_case 1 "$E502" 0 api graphql -f 'query={ repository { id } }')" == "0|2|1|out api graphql -f query={ repository { id } }" ]] || fail "gh: GraphQL 조회를 다시 하지 않음"
[[ "$(ghw_case 0 "" 8 pr checks 7 --json bucket)" == "8|1|0|out pr checks 7 --json bucket" ]] || fail "gh: 종료 코드(8 대기)·출력을 그대로 넘기지 않음: $(ghw_case 0 "" 8 pr checks 7 --json bucket)"
NF='GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)'
[[ "$(ghw_case 1 "$NF" 0 pr view 7)" == "1|1|0|" ]] && grep -qF 'Could not resolve' "$GW/err" || fail "gh: 일시 장애가 아닌 오류를 다시 함"
for args in "issue comment 7 --body x" "pr merge 7 --squash" "issue close 7" "pr checks 7 --watch --fail-fast" "api repos/o/r/issues/1/comments -f body=x" "api repos/o/r/issues/1 -X PATCH"; do
  # shellcheck disable=SC2086
  [[ "$(ghw_case 1 "$E502" 0 $args)" == "1|1|0|" ]] || fail "gh: 쓰기·--watch·POST api 를 다시 함($args): $(ghw_case 1 "$E502" 0 $args)"
done
[[ "$(ghw_case 1 "$E502" 0 api graphql -f 'query=mutation { x }')" == "1|1|0|" ]] || fail "gh: GraphQL mutation 을 다시 함"
[[ "$(grep -n '^for tool in gh jq git; do' "$SCRIPT" | cut -d: -f1)" -lt "$(grep -n '^gh() {' "$SCRIPT" | cut -d: -f1)" ]] || fail "gh 함수가 도구 검사보다 먼저 정의됨(gh 가 없어도 검사를 통과한다)"
grep -qF 'branch="$(gh pr view "${pr}" --json headRefName -q .headRefName || true)"' "$SCRIPT" && grep -qF '[[ -z "$branch" ]] || git -C "$ROOT" push -q origin --delete "${branch}"' "$SCRIPT" \
  || fail "병합 뒤 브랜치 조회가 실패하면 멈추거나 빈 이름으로 지움"
echo "ok  gh 읽기 재시도(읽기만 — 쓰기·--watch·POST api·mutation 은 한 번, 출력·종료 코드 그대로)·병합 뒤 브랜치 조회 실패에 멈추지 않음"

# CI 대기: --watch 는 API 오류 한 번에도 1 이다(체크 실패와 같은 코드). 1 이면 체크 상태를 다시 읽어 실패·취소가 있을 때만 실패, 다 통과면
# 통과, 도는 체크가 있으면 GH_TRIES 번까지 다시 본다. 체크 목록이 비었으면(재등록 중 — 이슈 #24) 체크가 다시 나타나기를 기다린 뒤 다시 보고,
# 나타나지 않거나 GH_TRIES 번 뒤에도 비어 있으면 실패. --watch 의 stderr 는 루프 로그에 섞이지 않는다
sed -n '/^ci_passed() {/,/^}/p; /^wait_checks_appear() {/,/^}/p; /^bg_wait() {/,/^}/p' "$SCRIPT" > "$GW/ci.sh"
grep -q '^ci_passed() {' "$GW/ci.sh" && grep -q '^bg_wait() {' "$GW/ci.sh" || fail "ci_passed·bg_wait 를 찾지 못함"
cat > "$GW/bin/gh" <<'GH'
#!/usr/bin/env bash
case " $* " in
  *" --watch "*) c=$(( $(cat "$GW/w") + 1 )); echo "$c" > "$GW/w"; echo "no checks reported on the 'issue-7' branch" >&2; set -- $WATCH; i=$c; [[ $i -le $# ]] || i=$#; exit "${!i}" ;;
  *" bucket "*) printf '%s\n' "$BUCKETS" ;;
  *" name "*) c=$(( $(cat "$GW/n") + 1 )); echo "$c" > "$GW/n"; set -- $NAMES; i=$c; [[ $i -le $# ]] || i=$#; echo "${!i}" ;;
esac
GH
ci2_case() {  # $1 --watch 가 차례로 낼 종료 코드(공백, 마지막 값이 이어짐), $2 체크 상태(bucket), $3 체크 개수가 차례로 낼 값(기본 1),
              # $4 CI_APPEAR_TIMEOUT_SEC(기본 5) → "종료 코드|watch 횟수|경고 수|stderr 줄 수"
  echo 0 > "$GW/w"; echo 0 > "$GW/n"; : > "$GW/warns"
  (cd "$GW" && PATH="$GW/bin:$PATH" GW="$GW" WATCH="$1" BUCKETS="$2" NAMES="${3:-1}" APPEAR="${4:-5}" bash -c '
    set -euo pipefail
    log() { [[ "$1" != warn ]] || echo x >> "$GW/warns"; }
    GH_TRIES=3; CI_APPEAR_TIMEOUT_SEC="$APPEAR"; BG_PID=""
    source ci.sh
    rc=0; ci_passed 7 2> "$GW/err" || rc=$?
    echo "$rc|$(cat "$GW/w")|$(grep -c x "$GW/warns" || true)|$(wc -l < "$GW/err" | tr -d " ")"')
}
[[ "$(ci2_case 0 "")" == "0|1|0|0" ]] || fail "ci_passed: 통과한 watch: $(ci2_case 0 "")"
[[ "$(ci2_case 1 "fail pass")" == "1|1|0|0" && "$(ci2_case 1 "cancel pass")" == "1|1|0|0" ]] || fail "ci_passed: 실패·취소한 체크가 있는데 실패가 아님, 또는 --watch 의 stderr 가 로그에 섞임: $(ci2_case 1 "fail pass")"
[[ "$(ci2_case 1 "pass skipping")" == "0|1|1|0" ]] || fail "ci_passed: watch 는 1 이지만 다 통과했는데 실패로 봄: $(ci2_case 1 "pass skipping")"
[[ "$(ci2_case "1 0" "pass pending")" == "0|2|1|0" ]] || fail "ci_passed: 도는 체크가 있는데 다시 보지 않음: $(ci2_case "1 0" "pass pending")"
[[ "$(ci2_case 1 "pending")" == "1|3|2|0" ]] || fail "ci_passed: GH_TRIES 번 뒤에도 끝내지 않음: $(ci2_case 1 pending)"
# 빈 체크 목록(#24): 체크가 다시 나타나면 다시 본다 — 두 번째 watch 가 통과하면 통과(경고 1: 재등록 대기). 끝내 비어 있으면 GH_TRIES 번 뒤 실패
# (경고 3: 대기 2 + 포기 1). 체크가 다시 나타나지 않으면(개수 1 → 0, 대기 상한 0초) 바로 실패(경고 2: 대기 + 나타나지 않음)
[[ "$(ci2_case "1 0" "")" == "0|2|1|0" ]] || fail "ci_passed: 빈 체크 목록 뒤 체크가 다시 나타났는데 실패로 봄: $(ci2_case "1 0" "")"
[[ "$(ci2_case 1 "")" == "1|3|3|0" ]] || fail "ci_passed: 체크 목록이 끝내 비어 있으면 GH_TRIES 번 뒤 실패여야: $(ci2_case 1 "")"
[[ "$(ci2_case 1 "" "1 0" 0)" == "1|1|2|0" ]] || fail "ci_passed: 빈 체크 목록 뒤 체크가 다시 나타나지 않으면 실패여야: $(ci2_case 1 "" "1 0" 0)"
[[ "$(ci2_case 1 "" "0" 0)" == "1|0|1|0" ]] || fail "ci_passed: 체크가 처음부터 없으면 실패여야: $(ci2_case 1 "" "0" 0)"
# 체크가 끝내 등록되지 않은 실패만 CI_NO_CHECKS=1 이다 — repair_ci 가 '실패' 대신 진단 프롬프트(job 수·githubstatus·빈 커밋)를 고른다
# (2026-11-11 rental-portal #833: Actions 장애로 job 0개인 실행이 queued 에 굳었다). 실패·취소한 체크로 끝난 실패와 통과는 0 이다
ci_no_checks_case() {  # ci2_case 와 같은 인자 → "종료 코드|CI_NO_CHECKS"
  echo 0 > "$GW/w"; echo 0 > "$GW/n"
  (cd "$GW" && PATH="$GW/bin:$PATH" GW="$GW" WATCH="$1" BUCKETS="$2" NAMES="${3:-1}" APPEAR="${4:-5}" bash -c '
    set -euo pipefail
    log() { :; }
    GH_TRIES=3; CI_APPEAR_TIMEOUT_SEC="$APPEAR"; BG_PID=""; CI_NO_CHECKS=1
    source ci.sh
    rc=0; ci_passed 7 2> /dev/null || rc=$?
    echo "$rc|$CI_NO_CHECKS"')
}
[[ "$(ci_no_checks_case 1 "" "0" 0)" == "1|1" ]] || fail "ci_passed: 체크가 처음부터 없는 실패는 CI_NO_CHECKS=1 이어야: $(ci_no_checks_case 1 "" "0" 0)"
[[ "$(ci_no_checks_case 1 "" "1 0" 0)" == "1|1" ]] || fail "ci_passed: 빈 목록 뒤 다시 나타나지 않은 실패는 CI_NO_CHECKS=1 이어야: $(ci_no_checks_case 1 "" "1 0" 0)"
[[ "$(ci_no_checks_case 1 "fail pass")" == "1|0" && "$(ci_no_checks_case 0 "")" == "0|0" ]] || fail "ci_passed: 실패한 체크·통과는 CI_NO_CHECKS=0 이어야(앞 값을 지움): $(ci_no_checks_case 1 "fail pass") $(ci_no_checks_case 0 "")"
grep -q 'if \[\[ "${CI_NO_CHECKS:-0}" -eq 1 \]\]; then' <(sed -n '/^repair_ci() {/,/^}/p' "$SCRIPT") || fail "repair_ci 가 CI_NO_CHECKS 로 프롬프트를 고르지 않음"
echo "ok  CI 대기(--watch 가 1 이면 체크 상태를 다시 읽어 실패가 있을 때만 실패, 빈 목록은 재등록 대기 뒤 다시 봄, stderr 는 로그에 섞이지 않음, 체크 미등록은 CI_NO_CHECKS)"

# 수리 끝 알아채기: idle 이 끝내 안 잡혀도(cmux lifecycle 공백) 새 커밋이 push 돼 REPAIR_SETTLE_SEC 동안 그대로이고 워크트리가 깨끗하면 끝.
# 커밋이 없거나 워크트리가 더러우면 제한 시간까지 기다린다(1). idle 이 잡히면 새 커밋이 있을 때 바로 끝(0), 새 커밋이 아직 없으면 화면이
# 그대로인 idle 을 IDLE_STRIKES 번 연달아 볼 때만 끝(호출부가 "새 커밋 없음"으로 멈춘다) — 2026-10-20 rental-portal #251 에서 수리
# 프롬프트 직후의 묵은 idle 하나로 5초 만에 멈췄고 워커는 2분 뒤 push 했다
repair_case() {  # $1 수리 뒤 head(공백으로 가른 차례, 마지막 값이 이어짐), $2 커밋 안 된 파일(빈 값이면 깨끗), $3 terminal_idle 종료 코드,
                 # $4 terminal_tail 화면(차례, 마지막 값이 이어짐) → "종료 코드|경고 줄 수"
  (cd "$W" && W="$W" NEWHEAD="$1" DIRTY="$2" IRC="$3" SCREENS="${4:-same}" HC="$W/hc" TC="$W/tc" bash -c '
    set -euo pipefail
    echo 0 > "$HC"; echo 0 > "$TC"; warns="$W/warns"; : > "$warns"
    nth() { local i="$1"; shift; [[ $i -le $# ]] || i=$#; echo "${!i}"; }   # $1 번째 값(넘치면 마지막)
    send_prompt() { :; }; progress_check() { :; }; die() { echo "die $*"; exit 9; }; idle_wait_ms() { echo 1; }
    terminal_idle() { sleep 0.05; return "$IRC"; }
    terminal_tail() { local c; c=$(( $(cat "$TC") + 1 )); echo "$c" > "$TC"; nth "$c" $SCREENS; }
    pr_head_sha() { local c; c=$(( $(cat "$HC") + 1 )); echo "$c" > "$HC"; [[ $c -eq 1 ]] && echo aaa1111 || nth $(( c - 1 )) $NEWHEAD; }
    progress_dirty() { printf "%s" "$DIRTY"; }
    log() { [[ "$1" != warn ]] || echo x >> "$warns"; }
    PROGRESS_SEC=0; REPAIR_SETTLE_SEC=0; CUR_N=7; BACKEND_NAME=x; IDLE_STRIKES=3; IDLE_RECHECK_SEC=0
    source fn.sh
    rc=0; repair h "고쳐라" $(( $(date +%s) + 2 )) 77 || rc=$?
    echo "$rc|$(grep -c x "$warns" || true)"')
}
[[ "$(repair_case bbb2222 "" 1)" == "0|1" ]] || fail "repair: 새 커밋이 그대로이고 워크트리가 깨끗한데 끝내지 않음: $(repair_case bbb2222 "" 1)"
[[ "$(repair_case aaa1111 "" 1)" == "1|0" ]] || fail "repair: 새 커밋이 없는데 끝냄: $(repair_case aaa1111 "" 1)"
[[ "$(repair_case bbb2222 "a.ts" 1)" == "1|0" ]] || fail "repair: 커밋 안 된 변경이 있는데 끝냄: $(repair_case bbb2222 a.ts 1)"
[[ "$(repair_case bbb2222 "" 0)" == "0|0" ]] || fail "repair: idle 이고 새 커밋이 있는데 바로 끝내지 않음: $(repair_case bbb2222 "" 0)"
[[ "$(repair_case aaa1111 "" 0)" == "0|3" ]] || fail "repair: 새 커밋 없는 idle 을 IDLE_STRIKES 번 보고 끝내지 않음: $(repair_case aaa1111 "" 0)"
[[ "$(repair_case "aaa1111 bbb2222" "" 0)" == "0|1" ]] || fail "repair: 묵은 idle 뒤 들어온 커밋으로 끝내지 않음(#251): $(repair_case "aaa1111 bbb2222" "" 0)"
[[ "$(repair_case aaa1111 "" 0 "s1 s2")" == "0|4" ]] || fail "repair: 화면이 바뀌면 idle 을 처음부터 세야: $(repair_case aaa1111 "" 0 "s1 s2")"
grep -q 'repair "${handle}" "PR #${pr} 이 ${BASE_BRANCH}과 충돌한다.* "$(ticket_deadline)" "${pr}"' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -q 'repair "${handle}" "$prompt" "$deadline" "${pr}"' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -q 'prompt="PR #${pr} 의 CI가 실패했다' "$KIT/files/scripts/ticket-loop.sh" || fail "수리 두 곳이 PR 번호를 넘기지 않음"
echo "ok  수리 끝 알아채기(idle 없이 새 커밋, 새 커밋 없는 idle 은 연달아 볼 때만)"

# #11: 백엔드가 idle 을 돌려줘도 Claude Code 세션 기록(CLAUDE_CONFIG_DIR/projects/<WT_PATH 변환>/ 아래 *.jsonl, subagents/ 포함)이
# SESSION_LOG_FRESH_SEC 안에 갱신됐으면 일하는 중 — strike 를 세지 않고 그 idle 은 오판으로 센다(화면이 바뀐 경우와 같은 처리). 기록이 창 밖이거나
# 폴더가 없거나 AGENT 가 codex 면 전처럼 센다. 로그 줄은 연속된 idle 판정에서 한 번. 수리 대기·수습 대기도 같은 가드다.
# 2026-10-22 rental-portal #266: strike 3회 중 앞의 2회는 워커가 도구를 7번 호출하던 중이었다
SG="$W/sg"; rm -rf "$SG"; mkdir -p "$SG"
# 헬퍼 자체: 폴더 없음 / 빈 폴더 / 창 밖 파일 / subagents/ 아래 새 파일 / 창이 -1 이면 새 파일도 밖 / codex / 빈 경로 → "종료 코드:경과 초 "
out="$(cd "$W" && SG="$SG" bash -c 'set -euo pipefail; source fn.sh; AGENT=claude; CLAUDE_CONFIG_DIR="$SG/cfg"; d="$(claude_project_dir /wt/x)"
  r() { local rc=0; session_active_recently "$1" || rc=$?; printf "%s:%s " "$rc" "${SESSION_LOG_AGE:-}"; }
  SESSION_LOG_FRESH_SEC=30; r /wt/x; mkdir -p "$d/s1/subagents"; r /wt/x
  echo "{}" > "$d/s1.jsonl"; touch -t 202001010000 "$d/s1.jsonl"; r /wt/x
  echo "{}" > "$d/s1/subagents/agent-a.jsonl"; r /wt/x; SESSION_LOG_FRESH_SEC=-1; r /wt/x
  SESSION_LOG_FRESH_SEC=30; AGENT=codex; r /wt/x; AGENT=claude; r ""')"
[[ "$out" =~ ^"1: 1: 1:"[0-9]+" 0:"[01]" 1:"[01]" 1: 1: "$ ]] || fail "session_active_recently: $out (기대 1: 1: 1:<옛 경과> 0:0 1:0 1: 1: )"
# $1 AGENT, $2 세션 기록 파일(세션 폴더 기준, 빈 값이면 폴더를 만들지 않음), $3 그 파일을 창 밖(2020년)으로 되돌릴 terminal_idle 호출 번호,
# $4 terminal_idle 이 "일하는 중"(1)을 돌려줄 호출 번호들 → "종료 코드|PR|오판 수|가드 로그 줄 수"
guard_case() {
  (cd "$W" && SG="$SG" AG="$1" JF="$2" STALE_AT="${3:-}" BUSY_AT="${4:-}" bash -c '
    set -euo pipefail
    rm -rf "$SG/cfg"; : > "$SG/glog"; echo 0 > "$SG/icnt"
    source fn.sh
    AGENT="$AG"; WT_PATH="/wt/o-r/worktrees/issue-7"; CLAUDE_CONFIG_DIR="$SG/cfg"; SDIR="$(claude_project_dir "$WT_PATH")"
    if [[ -n "$JF" ]]; then mkdir -p "$(dirname "$SDIR/$JF")"; echo "{}" > "$SDIR/$JF"; fi
    log() { [[ "$*" != *"still working"* ]] || echo x >> "$SG/glog"; }; idle_wait_ms() { echo 1; }
    terminal_idle() { local c; c=$(( $(cat "$SG/icnt") + 1 )); echo "$c" > "$SG/icnt"
      [[ -z "$STALE_AT" || -z "$JF" || $c -lt $STALE_AT ]] || touch -t 202001010000 "$SDIR/$JF"
      [[ " $BUSY_AT " != *" $c "* ]] || return 1; return 0; }
    terminal_tail() { echo same; }; open_pr_for() { :; }; pr_created_epoch() { :; }; pr_settle() { :; }
    PROGRESS_SEC=0; IDLE_WAIT_MS=1; STARTUP_GRACE_SEC=0; IDLE_RECHECK_SEC=0; IDLE_STRIKES=3; SESSION_LOG_FRESH_SEC=30
    IDLE_FP_FILE="$(mktemp)"; rc=0
    bg_wait wait_for_pr 7 h $(( $(date +%s) + 60 )) > out || rc=$?
    echo "$rc|$(cat out)|$(idle_fp_count)|$(grep -c x "$SG/glog" || true)"; rm -f "$IDLE_FP_FILE"')
}
out="$(guard_case claude s1.jsonl 3)"; [[ "$out" == "1||2|1" ]] || fail "세션 기록이 방금 갱신됐는데 strike 를 셈(오판으로 세고 로그는 한 번): $out (기대 1||2|1)"
out="$(guard_case claude s1.jsonl 1)"; [[ "$out" == "1||0|0" ]] || fail "세션 기록이 창 밖인데 strike 를 세지 않음: $out (기대 1||0|0)"
out="$(guard_case codex s1.jsonl 3)"; [[ "$out" == "1||0|0" ]] || fail "AGENT=codex 인데 세션 기록을 봄: $out (기대 1||0|0)"
out="$(guard_case claude "" 3)"; [[ "$out" == "1||0|0" ]] || fail "세션 폴더가 없는데 strike 를 세지 않음: $out (기대 1||0|0)"
out="$(guard_case claude s1/subagents/agent-a.jsonl 3)"; [[ "$out" == "1||2|1" ]] || fail "subagents/ 아래 기록만 갱신돼도 일하는 중으로 봐야: $out (기대 1||2|1)"
out="$(guard_case claude s1.jsonl 4 2)"; [[ "$out" == "1||2|2" ]] || fail "idle 이 풀렸다 다시 잡히면 가드 로그를 다시 한 번: $out (기대 1||2|2)"
# 수리 대기(repair: 새 커밋 없는 idle)·수습 대기(wait_for_verdict: 판정 없는 idle)도 같은 가드 — $1 어느 대기, $2 AGENT, $3 창 밖으로 되돌릴
# terminal_idle 호출 번호 → "종료 코드|경고 줄 수|가드 로그 줄 수"
guard_wait_case() {
  (cd "$W" && SG="$SG" WHICH="$1" AG="$2" STALE_AT="$3" bash -c '
    set -euo pipefail
    rm -rf "$SG/cfg"; : > "$SG/glog"; : > "$SG/warns"; echo 0 > "$SG/icnt"
    source fn.sh
    AGENT="$AG"; WT_PATH="/wt/o-r/worktrees/issue-7"; CLAUDE_CONFIG_DIR="$SG/cfg"; SDIR="$(claude_project_dir "$WT_PATH")"
    mkdir -p "$SDIR"; echo "{}" > "$SDIR/s1.jsonl"
    log() { [[ "$*" != *"still working"* ]] || echo x >> "$SG/glog"; [[ "${1:-}" != warn ]] || echo x >> "$SG/warns"; }
    idle_wait_ms() { echo 1; }; send_prompt() { :; }; progress_check() { :; }; progress_reset() { :; }; progress_dirty() { :; }
    terminal_idle() { local c; c=$(( $(cat "$SG/icnt") + 1 )); echo "$c" > "$SG/icnt"; [[ $c -lt $STALE_AT ]] || touch -t 202001010000 "$SDIR/s1.jsonl"; return 0; }
    terminal_tail() { echo same; }; pr_head_sha() { echo aaa1111; }; verdict_written() { return 1; }; die() { echo "die $*"; exit 9; }
    PROGRESS_SEC=0; REPAIR_SETTLE_SEC=0; CUR_N=7; BACKEND_NAME=x; STARTUP_GRACE_SEC=0; IDLE_RECHECK_SEC=0; IDLE_STRIKES=3; SESSION_LOG_FRESH_SEC=30
    rc=0
    case "$WHICH" in
      repair) repair h "고쳐라" $(( $(date +%s) + 60 )) 77 || rc=$? ;;
      verdict) bg_wait wait_for_verdict 7 h "$SG/no-verdict.json" $(( $(date +%s) + 60 )) "$WT_PATH" || rc=$? ;;
    esac
    echo "$rc|$(grep -c x "$SG/warns" || true)|$(grep -c x "$SG/glog" || true)"')
}
out="$(guard_wait_case repair claude 3)"; [[ "$out" == "0|3|1" ]] || fail "repair: 세션 기록이 방금 갱신됐는데 strike 를 셈: $out (기대 0|3|1)"
out="$(guard_wait_case repair codex 3)"; [[ "$out" == "0|3|0" ]] || fail "repair: AGENT=codex 인데 세션 기록을 봄: $out (기대 0|3|0)"
out="$(guard_wait_case verdict claude 3)"; [[ "$out" == "1|3|1" ]] || fail "wait_for_verdict: 세션 기록이 방금 갱신됐는데 strike 를 셈: $out (기대 1|3|1)"
out="$(guard_wait_case verdict codex 3)"; [[ "$out" == "1|3|0" ]] || fail "wait_for_verdict: AGENT=codex 인데 세션 기록을 봄: $out (기대 1|3|0)"
echo "ok  세션 기록이 방금 갱신된 idle 은 strike 가 아님(#11 — PR·수리·수습 대기, subagents/ 포함, 로그는 연속 idle 에 한 번)"

# #10: strike 를 세기 전에 워커 화면을 분류한다(screen_kind — 세션 기록 가드 뒤). 사용량 한도 문구(USAGE_LIMIT_REGEX)는 idle 이면 strike 없이
# usage_limit 로 멈추고 사유에 그 줄(+ 재설정 시각 문구)이 들어간다. 권한 확인 창 문구(PERMISSION_PROMPT_REGEX)가 든 화면이 PROMPT_STALL_SEC 동안
# 글자 그대로면 idle 신호가 없어도(타임아웃으로 돌아온 바퀴) worker_no_pr 로 멈춘다 — 짧게 머물다 화면이 바뀌면 다시 센다. 빈 정규식(codex)은
# 감지하지 않아 전처럼 idle strike 다. 시계는 가짜다(date +%s — terminal_idle 한 번에 60초).
# 2026-10 실측: rental-portal #262(한도 문구를 idle 로 세다 수습 세션까지 같은 한도에 걸림), #3(확인 창에 27분, 로그 없음)
SC="$W/sc"; rm -rf "$SC"; mkdir -p "$SC"
LIMIT_A=$'│ > /implement 7\n│  You\'ve reached your Fable limit · resets 3pm (Asia/Seoul)'
LIMIT_B=$'│  Claude usage limit reached.\n│  Try again at 15:00 (Asia/Seoul)\n│ ❯'
# #52 실측 화면 꼬리(2026-11, Claude Code 주간 한도 — 서브에이전트의 API 오류 줄, 대문자로 시작하는 "Usage limit reached", 상태줄)
LIMIT_C=$'⏺ Agent "Spec review of #7 diff" failed: Agent terminated early due to an API error: You\'ve hit your weekly limit · resets 10am (Asia/Seoul) (error type rate_limit, HTTP 429, ...)\n  ⎿  You\'ve hit your weekly limit · resets 10am (Asia/Seoul)\n⏺ Usage limit reached · continuing automatically at 10am · esc to cancel\n  ⚠ Usage limit reached · limit resets 10am\n    Continuing automatically at 10am · Esc to cancel · /usage-credits to continue now\n  Context █████░░░░░ 51% │ Usage ⚠ Limit reached (resets in 2h 24m)'
LIMIT_D=$'  ⎿  You\'ve hit your weekly limit · resets 10am (Asia/Seoul)\n│ ❯'
CONTEXT_S=$'  Context limit reached · /compact or /clear to continue\n│ ❯'
PROMPT_S=$'This shell -c script runs rm and could not be checked\n Do you want to proceed?\n ❯ 1. Yes\n   2. No'
WORK_S=$'⠋ Running tests… (2m 10s · ↓ 1.2k tokens)'
# $1 terminal_idle 이 idle(0)을 돌려줄 호출 번호들(all 이면 전부, 빈 값이면 전부 타임아웃), $2 화면, $3 이 호출 번호부터 $4 화면으로 바뀜(빈 값이면 안 바뀜),
# $5 프리셋(claude: 정규식 기본값, codex: 빈 값), $6 PROMPT_STALL_SEC, $7 BACKGROUND_WAIT_SEC(#69) → "종료 코드|종류|사유|경고 줄 수|오판 수"
# (경고가 아닌 로그 줄은 $SC/log, 환경변수 ACTIVE_AT 은 세션 기록이 방금 갱신된 것으로 볼 호출 번호들)
screen_case() {
  (cd "$W" && SC="$SC" IDLE_AT="$1" SCREEN_A="$2" SWITCH_AT="${3:-}" SCREEN_B="${4:-}" MODE="${5:-claude}" STALL="${6:-300}" BG_SEC="${7:-900}" UL_RE="$CLAUDE_UL_RE" BG_RE="$CLAUDE_BG_RE" bash -c '
    set -euo pipefail
    echo 0 > "$SC/clock"; echo 0 > "$SC/icnt"; : > "$SC/warns"; : > "$SC/stop"; : > "$SC/log"
    source fn.sh
    date() { if [[ "${1:-}" == +%s ]]; then echo $(( 1700000000 + $(cat "$SC/clock") )); else command date "$@"; fi; }
    log() { if [[ "${1:-}" == warn ]]; then echo x >> "$SC/warns"; else echo "$*" >> "$SC/log"; fi; }; idle_wait_ms() { echo 1; }
    terminal_idle() { local c; c=$(( $(cat "$SC/icnt") + 1 )); echo "$c" > "$SC/icnt"; echo $(( $(cat "$SC/clock") + 60 )) > "$SC/clock"
      if [[ "$IDLE_AT" == all || " $IDLE_AT " == *" $c "* ]]; then return 0; fi; return 1; }
    terminal_tail() { local c; c="$(cat "$SC/icnt")"; if [[ -n "$SWITCH_AT" && $c -ge $SWITCH_AT ]]; then printf "%s\n" "$SCREEN_B"; else printf "%s\n" "$SCREEN_A"; fi; }
    open_pr_for() { :; }; pr_created_epoch() { :; }; pr_settle() { :; }
    if [[ -n "${ACTIVE_AT:-}" ]]; then session_active_recently() { SESSION_LOG_AGE=1; [[ " $ACTIVE_AT " == *" $(cat "$SC/icnt") "* ]]; }; fi
    if [[ "$MODE" == claude ]]; then USAGE_LIMIT_REGEX="$UL_RE"; PERMISSION_PROMPT_REGEX="Do you want to proceed\\?"; BACKGROUND_WAIT_REGEX="$BG_RE"; else USAGE_LIMIT_REGEX=""; PERMISSION_PROMPT_REGEX=""; BACKGROUND_WAIT_REGEX=""; fi
    BACKGROUND_WAIT_SEC="$BG_SEC"; USAGE_LIMIT_WAIT_SEC="${UL_WAIT:-0}"; notify() { :; }   # 한도 대기(#12)는 끈 채 — 지금과 같은 경로(아래 #12 검사가 켠다)
    AGENT="$MODE"; WT_PATH=""; PROGRESS_SEC=0; IDLE_WAIT_MS=1; STARTUP_GRACE_SEC=0; IDLE_RECHECK_SEC=0; IDLE_STRIKES=3; SESSION_LOG_FRESH_SEC=30; PROMPT_STALL_SEC="$STALL"
    IDLE_FP_FILE="$(mktemp)"; WAIT_STOP_FILE="$SC/stop"; rc=0
    bg_wait wait_for_pr 7 h $(( $(date +%s) + 660 )) > out || rc=$?
    wait_stop_read
    echo "$rc|$WAIT_STOP_KIND|$WAIT_STOP_REASON|$(grep -c x "$SC/warns" || true)|$(idle_fp_count)"; rm -f "$IDLE_FP_FILE"')
}
out="$(screen_case all "$LIMIT_A")"
[[ "$out" == "1|usage_limit|worker hit the usage limit: You've reached your Fable limit · resets 3pm (Asia/Seoul)|0|0" ]] || fail "idle + 한도 문구: strike 없이 usage_limit 이어야: $out"
out="$(screen_case all "$LIMIT_B")"
[[ "$out" == "1|usage_limit|worker hit the usage limit: Claude usage limit reached. — Try again at 15:00 (Asia/Seoul)|0|0" ]] || fail "한도 문구 + 다른 줄의 재설정 시각: 사유 뒤에 붙어야: $out"
# #52: 대문자로 시작하는 "Usage limit reached"와 "You've hit your weekly limit"도 한도다. 맞은 줄(마지막)에 재설정 시각이 있으면 다른 줄(API 오류
# 줄)의 문구를 덧붙이지 않는다. 맥락 한도("Context limit reached")는 한도가 아니다 — 전처럼 idle strike
out="$(screen_case all "$LIMIT_C")"
[[ "$out" == "1|usage_limit|worker hit the usage limit: ⚠ Usage limit reached · limit resets 10am|0|0" ]] || fail "#52 실측 화면: strike 없이 usage_limit, 재설정 시각은 맞은 줄 그대로여야: $out"
out="$(screen_case all "$LIMIT_D")"
[[ "$out" == "1|usage_limit|worker hit the usage limit: ⎿  You've hit your weekly limit · resets 10am (Asia/Seoul)|0|0" ]] || fail "#52 'hit your weekly limit' 줄만 있는 화면: $out"
out="$(screen_case all "$CONTEXT_S")"; [[ "$out" == "1|||3|0" ]] || fail "맥락 한도 문구를 사용량 한도로 읽음: $out (기대 1|||3|0)"
out="$(screen_case all $'  We reached your goal so the rate limit in the API client is fine now.\n│ ❯')"; [[ "$out" == "1|||3|0" ]] || fail "your … limit 이 멀리 떨어진 문장을 사용량 한도로 읽음: $out (기대 1|||3|0)"
out="$(screen_case all "$LIMIT_A" "" "" codex)"; [[ "$out" == "1|||3|0" ]] || fail "USAGE_LIMIT_REGEX 가 비면(codex) 전처럼 idle strike 여야: $out (기대 1|||3|0)"
out="$(screen_case "" "$LIMIT_A")"; [[ "$out" == "2|||0|0" ]] || fail "한도 문구는 idle 로 확인된 화면에서만(타임아웃 바퀴에서는 분류하지 않음): $out (기대 2|||0|0)"
out="$(screen_case "" "$PROMPT_S")"
[[ "$out" == "1|worker_no_pr|worker is waiting at a confirmation prompt: Do you want to proceed? (screen unchanged for 300s)|0|0" ]] || fail "idle 신호 없이 확인 창에 PROMPT_STALL_SEC 머묾: worker_no_pr 이어야: $out"
out="$(screen_case "" "$PROMPT_S" 4 "$WORK_S")"; [[ "$out" == "2|||0|0" ]] || fail "확인 창이 PROMPT_STALL_SEC 보다 짧게 머물다 화면이 바뀌면 멈추면 안 됨: $out (기대 2|||0|0)"
out="$(screen_case "" "$PROMPT_S" 4 "$WORK_S" claude 120)"; [[ "$out" == "1|worker_no_pr|"*"(screen unchanged for 120s)|0|0" ]] || fail "PROMPT_STALL_SEC 를 줄이면 그 안에 멈춰야(체류 시간이 상수를 따름): $out"
out="$(screen_case all "$PROMPT_S")"; [[ "$out" == "1|||3|0" ]] || fail "idle 신호가 살아 있으면 strike 세 번이 먼저 찬다(전과 같은 경로): $out (기대 1|||3|0)"
out="$(screen_case all "$PROMPT_S" "" "" claude 60)"; [[ "$out" == "1|worker_no_pr|"*"(screen unchanged for 60s)|1|0" ]] || fail "idle 바퀴에서도 체류 시간이 차면 확인 창으로 멈춰야: $out"
out="$(screen_case "" "$PROMPT_S" "" "" codex)"; [[ "$out" == "2|||0|0" ]] || fail "PERMISSION_PROMPT_REGEX 가 비면 확인 창을 보지 않아야: $out (기대 2|||0|0)"
out="$(screen_case "" "$WORK_S")"; [[ "$out" == "2|||0|0" ]] || fail "일하는 화면은 아무것도 아님: $out (기대 2|||0|0)"
# #69: 백그라운드 셸을 기다리며 턴을 끝낸 워커(화면 꼬리에 BACKGROUND_WAIT_REGEX)는 같은 화면으로 BACKGROUND_WAIT_SEC 까지 strike 를 세지 않는다.
# 2026-11 실측 pdmate #238 — 검증을 백그라운드로 띄우고 턴을 끝낸 워커를 strike 셋에 멈췄고, 24초 뒤 검증이 통과해 워커가 혼자 PR 을 열었다
BG_S=$'✻ Brewed for 9m 50s · done 오후 7:24 · 1 shell still running\n  ⏵⏵ bypass permissions on · 1 shell'
BG_S2=$'✻ Brewed for 12m 3s · done 오후 7:31 · 2 shells still running\n  ⏵⏵ bypass permissions on · 2 shells'   # 복수형은 추정
DONE_S=$'✻ Brewed for 9m 50s · done 오후 7:24\n  ⏵⏵ bypass permissions on'
bg_logs() { printf '%s|%s' "$(grep -c 'background shell' "$SC/log" || true)" "$(grep -c 'counting idle strikes' "$SC/log" || true)"; }   # "가드 줄(상한 줄 포함)|상한 줄"
for s in "$BG_S" "$BG_S2"; do
  out="$(screen_case all "$s")"; [[ "$out" == "2|||0|11" && "$(bg_logs)" == "1|0" ]] || fail "백그라운드 셸을 기다리는 화면에 strike 를 셈(로그는 한 번): $out $(bg_logs) (기대 2|||0|11 1|0)"
done
out="$(screen_case all "$DONE_S")"; [[ "$out" == "1|||3|0" ]] || fail "백그라운드 문구가 없으면 전처럼 strike 세 번: $out (기대 1|||3|0)"
out="$(screen_case all "$BG_S" "" "" codex)"; [[ "$out" == "1|||3|0" ]] || fail "BACKGROUND_WAIT_REGEX 가 비면(codex) 전처럼 strike 세 번: $out (기대 1|||3|0)"
# 상한(여기서는 300초 — 시계는 idle 한 번에 60초, 제한 시간 660초): 같은 화면이 넘기면 그때부터 strike, 한 줄 남긴다. 0 이면 가드를 끈다
out="$(screen_case all "$BG_S" "" "" claude 300 300)"; [[ "$out" == "1|||3|5" && "$(bg_logs)" == "2|1" ]] || fail "BACKGROUND_WAIT_SEC 를 넘긴 같은 화면은 strike 세 번에 멈춰야: $out $(bg_logs) (기대 1|||3|5 2|1)"
out="$(screen_case all "$BG_S" "" "" claude 300 0)"; [[ "$out" == "1|||3|0" && "$(bg_logs)" == "0|0" ]] || fail "BACKGROUND_WAIT_SEC=0 이면 가드가 꺼져야: $out $(bg_logs) (기대 1|||3|0 0|0)"
# 화면이 바뀌거나(문구는 그대로 — 로그는 되풀이하지 않는다) 워커가 다시 일하면(4번째가 idle 아님) 시계가 처음부터
out="$(screen_case all "$BG_S" 4 "$BG_S2" claude 300 300)"; [[ "$out" == "1|||3|8" && "$(bg_logs)" == "2|1" ]] || fail "기다리던 중 화면이 바뀌면 상한 시계가 처음부터여야: $out $(bg_logs) (기대 1|||3|8 2|1)"
out="$(screen_case "1 2 3 5 6 7 8 9 10 11" "$BG_S" "" "" claude 300 300)"; [[ "$out" == "2|||2|8" && "$(bg_logs)" == "3|1" ]] || fail "기다리던 중 워커가 다시 일하면 상한 시계가 처음부터여야: $out $(bg_logs) (기대 2|||2|8 3|1)"
out="$(ACTIVE_AT=4 screen_case all "$BG_S" "" "" claude 300 300)"; [[ "$out" == "2|||2|9" && "$(bg_logs)" == "3|1" ]] || fail "기다리던 중 세션 기록이 갱신되면 상한 시계가 처음부터여야: $out $(bg_logs) (기대 2|||2|9 3|1)"
out="$(screen_case all "$BG_S" 8 "$BG_S2" claude 300 300)"; [[ "$out" == "2|||2|11" && "$(bg_logs)" == "3|1" ]] || fail "strike 를 세던 중 화면이 바뀌면 다시 기다려야: $out $(bg_logs) (기대 2|||2|11 3|1)"
# 사용량 한도·확인 창이 함께 있으면 가드가 걸리지 않는다(전과 같은 경로 — 한도는 바로, 확인 창은 strike 또는 PROMPT_STALL_SEC 체류)
out="$(screen_case all "$BG_S"$'\n'"$LIMIT_A")"; [[ "$out" == "1|usage_limit|worker hit the usage limit: "*"|0|0" ]] || fail "백그라운드 문구와 한도 문구가 함께 있으면 usage_limit 이어야: $out"
out="$(screen_case all "$BG_S"$'\n'"$PROMPT_S")"; [[ "$out" == "1|||3|0" && "$(bg_logs)" == "0|0" ]] || fail "백그라운드 문구와 확인 창이 함께 있으면 전처럼 strike 세 번: $out $(bg_logs) (기대 1|||3|0 0|0)"
out="$(screen_case all "$BG_S"$'\n'"$PROMPT_S" "" "" claude 60)"; [[ "$out" == "1|worker_no_pr|worker is waiting at a confirmation prompt: "*"(screen unchanged for 60s)|1|0" ]] || fail "백그라운드 문구와 함께여도 확인 창 체류가 차면 확인 창으로 멈춰야: $out"
# 수리 대기(repair)·수습 대기(wait_for_verdict)도 같은 분류 — $1 어느 대기, $2 idle 호출 번호들(all | 빈 값), $3 화면, $4 BACKGROUND_WAIT_SEC, $5 이 호출 번호부터 $6 화면으로
# 바뀜 → "종료 코드|종류|사유|경고 줄 수"
screen_wait_case() {
  (cd "$W" && SC="$SC" WHICH="$1" IDLE_AT="$2" SCREEN_A="$3" BG_SEC="${4:-900}" SWITCH_AT="${5:-}" SCREEN_B="${6:-}" UL_RE="$CLAUDE_UL_RE" BG_RE="$CLAUDE_BG_RE" bash -c '
    set -euo pipefail
    echo 0 > "$SC/clock"; echo 0 > "$SC/icnt"; : > "$SC/warns"; : > "$SC/stop"; : > "$SC/log"
    source fn.sh
    date() { if [[ "${1:-}" == +%s ]]; then echo $(( 1700000000 + $(cat "$SC/clock") )); else command date "$@"; fi; }
    log() { if [[ "${1:-}" == warn ]]; then echo x >> "$SC/warns"; else echo "$*" >> "$SC/log"; fi; }
    idle_wait_ms() { echo 1; }; send_prompt() { :; }; progress_check() { :; }; progress_reset() { :; }; progress_dirty() { :; }
    terminal_idle() { local c; c=$(( $(cat "$SC/icnt") + 1 )); echo "$c" > "$SC/icnt"; echo $(( $(cat "$SC/clock") + 60 )) > "$SC/clock"
      if [[ "$IDLE_AT" == all || " $IDLE_AT " == *" $c "* ]]; then return 0; fi; return 1; }
    terminal_tail() { local c; c="$(cat "$SC/icnt")"; if [[ -n "$SWITCH_AT" && $c -ge $SWITCH_AT ]]; then printf "%s\n" "$SCREEN_B"; else printf "%s\n" "$SCREEN_A"; fi; }; pr_head_sha() { echo aaa1111; }; verdict_written() { return 1; }; die() { echo "die $*"; exit 9; }
    if [[ -n "${ACTIVE_AT:-}" ]]; then session_active_recently() { SESSION_LOG_AGE=1; [[ " $ACTIVE_AT " == *" $(cat "$SC/icnt") "* ]]; }; fi
    USAGE_LIMIT_REGEX="$UL_RE"; PERMISSION_PROMPT_REGEX="Do you want to proceed\\?"; PROMPT_STALL_SEC=300; BACKGROUND_WAIT_REGEX="$BG_RE"; BACKGROUND_WAIT_SEC="$BG_SEC"
    USAGE_LIMIT_WAIT_SEC="${UL_WAIT:-0}"; notify() { echo "$*" >> "$SC/log"; }
    AGENT=claude; WT_PATH=""; PROGRESS_SEC=0; REPAIR_SETTLE_SEC=0; CUR_N=7; BACKEND_NAME=x; STARTUP_GRACE_SEC=0; IDLE_RECHECK_SEC=0; IDLE_STRIKES=3; SESSION_LOG_FRESH_SEC=30
    WAIT_STOP_FILE="$SC/stop"; rc=0
    case "$WHICH" in
      repair) repair h "고쳐라" $(( $(date +%s) + 660 )) 77 || rc=$? ;;
      verdict) bg_wait wait_for_verdict 7 h "$SC/no-verdict.json" $(( $(date +%s) + 660 )) /wt/x || rc=$? ;;
    esac
    wait_stop_read
    echo "$rc|$WAIT_STOP_KIND|$WAIT_STOP_REASON|$(grep -c x "$SC/warns" || true)"')
}
out="$(screen_wait_case repair all "$LIMIT_A")"; [[ "$out" == "0|usage_limit|worker hit the usage limit: You've reached your Fable limit · resets 3pm (Asia/Seoul)|0" ]] || fail "repair: idle + 한도 문구: $out"
out="$(screen_wait_case repair "" "$PROMPT_S")"; [[ "$out" == "0|worker_no_pr|worker is waiting at a confirmation prompt: Do you want to proceed? (screen unchanged for 300s)|0" ]] || fail "repair: idle 없이 확인 창: $out"
out="$(screen_wait_case repair all "$WORK_S")"; [[ "$out" == "0|||3" ]] || fail "repair: 보통 화면이면 전처럼 strike: $out (기대 0|||3)"
out="$(screen_wait_case verdict all "$LIMIT_A")"; [[ "$out" == "1|usage_limit|triage session hit the usage limit: You've reached your Fable limit · resets 3pm (Asia/Seoul)|0" ]] || fail "wait_for_verdict: idle + 한도 문구: $out"
out="$(UL_WAIT=10800 screen_wait_case verdict all "$LIMIT_A")"; [[ "$out" == "1|usage_limit|triage session hit the usage limit: You've reached your Fable limit · resets 3pm (Asia/Seoul)|0" ]] && ! grep -q 'waiting' "$SC/log" \
  || fail "wait_for_verdict: USAGE_LIMIT_WAIT_SEC 를 켜도 수습 세션은 기다리지 않고 바로 usage_limit 여야(#12): $out"
out="$(screen_wait_case verdict "" "$PROMPT_S")"; [[ "$out" == "1|worker_no_pr|triage session is waiting at a confirmation prompt: Do you want to proceed? (screen unchanged for 300s)|0" ]] || fail "wait_for_verdict: idle 없이 확인 창: $out"
out="$(screen_wait_case verdict all "$WORK_S")"; [[ "$out" == "1|||3" ]] || fail "wait_for_verdict: 보통 화면이면 전처럼 strike: $out (기대 1|||3)"
# #69: 두 대기도 백그라운드 대기 가드 — 상한 전에는 strike 없이 제한 시간까지, 상한을 넘기면 strike 세 번, 화면이 바뀌거나 워커가 다시 일하면 처음부터
for w in "repair 1 0" "verdict 2 1"; do   # 어느 대기, 제한 시간에 걸린 코드, strike 로 끝난 코드
  read -r which t_rc s_rc <<<"$w"
  out="$(screen_wait_case "$which" all "$BG_S")"; [[ "$out" == "$t_rc|||0" && "$(bg_logs)" == "1|0" ]] || fail "$which: 백그라운드 셸을 기다리는 화면에 strike 를 셈: $out $(bg_logs) (기대 $t_rc|||0 1|0)"
  out="$(screen_wait_case "$which" all "$BG_S" 300)"; [[ "$out" == "$s_rc|||3" && "$(bg_logs)" == "2|1" ]] || fail "$which: 상한을 넘긴 같은 화면은 strike 세 번: $out $(bg_logs) (기대 $s_rc|||3 2|1)"
  out="$(screen_wait_case "$which" all "$BG_S" 300 7 "$BG_S2")"; [[ "$out" == "$t_rc|||1" ]] || fail "$which: 화면이 바뀌면 상한 시계가 처음부터여야: $out (기대 $t_rc|||1)"
  out="$(screen_wait_case "$which" "1 2 3 5 6 7 8 9 10 11" "$BG_S" 300)"; [[ "$out" == "$t_rc|||2" ]] || fail "$which: 워커가 다시 일하면 상한 시계가 처음부터여야: $out (기대 $t_rc|||2)"
  out="$(ACTIVE_AT=4 screen_wait_case "$which" all "$BG_S" 300)"; [[ "$out" == "$t_rc|||2" ]] || fail "$which: 세션 기록이 갱신되면 상한 시계가 처음부터여야: $out (기대 $t_rc|||2)"
  out="$(screen_wait_case "$which" all "$BG_S"$'\n'"$LIMIT_A")"; [[ "$out" == "$s_rc|usage_limit|"* ]] || fail "$which: 한도 문구가 함께 있으면 usage_limit 이어야: $out"
done
# 호출부(screen_stop_check): 사용량 한도는 수습 없이 usage_limit 로 die, 확인 창은 worker_no_pr 수습(진단만) 뒤 die, 분류가 없으면 0 으로 돌아와
# 전처럼 간다. $1 WAIT_STOP_FILE 내용(종류<탭>사유, 빈 값이면 없음), $2 맥락 → 출력 줄들
stopchk_case() {
  (cd "$W" && SC="$SC" STOPC="$1" CTX="${2:-}" bash -c '
    set -euo pipefail
    source fn.sh
    printf "%s" "$STOPC" > "$SC/stop"; WAIT_STOP_FILE="$SC/stop"
    BRANCH_PREFIX=issue-; BACKEND_NAME=cmux; STOP_KIND=""; TRIAGE_NOTE=""
    die() { echo "die|$STOP_KIND|$*"; exit 9; }
    triage() { echo "triage|$1|$2"; TRIAGE_NOTE=" — triage (project): stuck on rm"; return 1; }
    rc=0; screen_stop_check 7 "$CTX" || rc=$?; echo "through|$rc|$STOP_KIND"') || true
}
out="$(stopchk_case $'usage_limit\tworker hit the usage limit: You have hit the usage limit — Try again at 15:00')"
[[ "$out" == "die|usage_limit|#7: worker hit the usage limit: You have hit the usage limit — Try again at 15:00. No triage (it would hit the same limit) — rerun the loop after the limit resets. The issue-7 worktree is kept in cmux. The worker may resume on its own when the limit resets and open a PR outside the loop — check for one before you rerun (the loop does not take over an open PR)." ]] \
  || fail "screen_stop_check: 사용량 한도는 수습 없이 usage_limit 로 멈춰야: $out"
out="$(stopchk_case $'worker_no_pr\tworker is waiting at a confirmation prompt: Do you want to proceed? (screen unchanged for 300s)' " while repairing PR #34")"
[[ "$out" == $'triage|worker_no_pr|#7: worker is waiting at a confirmation prompt: Do you want to proceed? (screen unchanged for 300s) while repairing PR #34. The loop does not answer prompts — check the issue-7 worktree in cmux. The worker may keep running outside the loop and open or update a PR — check for one before you rerun (the loop does not take over an open PR).\ndie|worker_no_pr|#7: worker is waiting at a confirmation prompt: Do you want to proceed? (screen unchanged for 300s) while repairing PR #34. The loop does not answer prompts — check the issue-7 worktree in cmux. The worker may keep running outside the loop and open or update a PR — check for one before you rerun (the loop does not take over an open PR). — triage (project): stuck on rm' ]] \
  || fail "screen_stop_check: 확인 창은 worker_no_pr 수습(진단만) 뒤 멈춰야: $out"
out="$(stopchk_case "")"; [[ "$out" == "through|0|" ]] || fail "screen_stop_check: 분류가 없으면 전처럼 가야: $out"
# #69: idle strike 로 멈춘 worker_no_pr 사유에도 같은 안내 — run_ticket 의 그 줄을 그대로 돌려 문장을 본다
NOPR="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" | grep -F 'worker stopped without a PR')"
[[ "$(wc -l <<<"$NOPR")" -eq 1 ]] || fail "run_ticket 의 worker_no_pr 사유 줄을 찾지 못함: $NOPR"
out="$(cd "$W" && bash -c 'set -euo pipefail; source fn.sh; n=7; BRANCH_PREFIX=issue-; BACKEND_NAME=cmux; eval "$1"; echo "$reason"' _ "$NOPR")"
[[ "$out" == "#7: worker stopped without a PR (a question or a failure?). Check the issue-7 worktree in cmux. The worker may keep running outside the loop and open or update a PR — check for one before you rerun (the loop does not take over an open PR)." ]] \
  || fail "worker_no_pr 사유에 루프 밖 PR 안내가 없음: $out"
# 배선: 세 대기가 screen_check 를 idle 바퀴(세션 기록 가드 뒤)와 타임아웃 바퀴 양쪽에서 부르고, 호출부 세 곳(PR 없이 멈춤·충돌 수리·CI 수리)이
# screen_stop_check 를 본다. 프리셋: claude 는 두 정규식 기본값, codex·그 외는 빈 값. 상수 PROMPT_STALL_SEC=300. 수습 대상 판정에 usage_limit 없음
[[ "$(grep -c 'sc=0; screen_check "${handle}" worker 1 "${n}" pr || sc=$?' "$KIT/files/scripts/ticket-loop.sh")" == 1 && "$(grep -c 'sc=0; screen_check "${handle}" worker 1 "${CUR_N}" || sc=$?' "$KIT/files/scripts/ticket-loop.sh")" == 1 \
  && "$(grep -c '! screen_check "${handle}" worker 0 || return' "$KIT/files/scripts/ticket-loop.sh")" == 2 \
  && "$(grep -c '! screen_check "$handle" "triage session" [01] || return 1' "$KIT/files/scripts/ticket-loop.sh")" == 2 ]] || fail "세 대기가 screen_check 를 idle·타임아웃 양쪽에서 부르지 않음"
grep -q '^    screen_stop_check "${n}"   # 사용량 한도' <(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh") \
  && [[ "$(grep -c 'screen_stop_check "${n}" " while repairing PR #${pr}"' "$KIT/files/scripts/ticket-loop.sh")" == 2 ]] || fail "호출부 세 곳이 screen_stop_check 를 보지 않음"
[[ "$CLAUDE_UL_RE" == 'usage limit reached|(weekly|[0-9]+-hour) limit reached|(hit|reached) your( [a-z0-9-]+)?( [a-z0-9-]+)? limit' ]] \
  && grep -qF 'line="$(grep -iE "$USAGE_LIMIT_REGEX" <<<"$tail"' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -qF 'PERMISSION_PROMPT_REGEX="${PERMISSION_PROMPT_REGEX:-Do you want to proceed\?}"' "$KIT/files/scripts/ticket-loop.sh" \
  && [[ "$(grep -cF 'USAGE_LIMIT_REGEX="${USAGE_LIMIT_REGEX:-}"' "$KIT/files/scripts/ticket-loop.sh")" == 2 && "$(grep -cF 'PERMISSION_PROMPT_REGEX="${PERMISSION_PROMPT_REGEX:-}"' "$KIT/files/scripts/ticket-loop.sh")" == 2 ]] \
  && grep -q '^PROMPT_STALL_SEC=300 ' "$KIT/files/scripts/ticket-loop.sh" || fail "프리셋(claude 기본값, codex·그 외 빈 값)·PROMPT_STALL_SEC 상수가 다름"
grep -q 'worker_no_pr) ;; \*) return 1 ;; esac' "$KIT/files/scripts/ticket-loop.sh" && ! grep -q 'usage_limit) resumable' "$KIT/files/scripts/ticket-loop.sh" || fail "usage_limit 가 수습 대상에 들어감"
for f in docs/loop.md docs/loop.ko.md; do grep -q 'USAGE_LIMIT_REGEX' "$KIT/$f" && grep -q 'PERMISSION_PROMPT_REGEX' "$KIT/$f" && grep -q 'PROMPT_STALL_SEC' "$KIT/$f" || fail "$f 변수 목록에 화면 분류 정규식이 없음"; done
grep -q '포그라운드' "$KIT/templates/.ticket-loop/worker-rules.md" && grep -q '600000' "$KIT/templates/.ticket-loop/worker-rules.md" || fail "워커 규칙 템플릿에 긴 검증을 포그라운드로 돌리는 규칙이 없음(#69)"
grep -q '`usage_limit`' "$KIT/files/.agents/skills/loop-triage/SKILL.md" || fail "loop-triage 스킬 종류 표에 usage_limit 가 없음"
! grep -q 'USAGE_LIMIT_REGEX\|PERMISSION_PROMPT_REGEX' "$KIT/files/.agents/skills/setup-ticket-loop/SKILL.md" || fail "setup-ticket-loop 결정 표에 화면 분류 정규식을 넣지 않기로 했다"
echo "ok  strike 전 화면 분류(#10 — 사용량 한도는 수습 없이 usage_limit, 확인 창 PROMPT_STALL_SEC 체류는 idle 없이도 worker_no_pr, 빈 정규식은 전처럼, 백그라운드 셸 대기는 BACKGROUND_WAIT_SEC 까지 strike 아님 #69)"

# #12: 사용량 한도에 걸린 워커는 멈추지 않고 USAGE_LIMIT_WAIT_SEC 까지 기다린다 — Claude Code 는 재설정 시각에 스스로 이어 간다(#52 실측).
# 대기 간격(idle_wait_ms — 여기서는 60초)마다 화면을 다시 보고, 한도 문구가 화면 끝에서 사라지거나 세션 기록이 갱신되거나 PR 이 열리면 평소
# 흐름으로 돌아간다(strike 0 부터). 상한을 넘기면 usage_limit 로 멈추고 사유에 기다린 시간을 붙인다. 기다린 초는 LIMIT_WAIT_FILE 로 부모에
# 넘어가(대기 함수는 서브셸에서 돈다) 마감을 그만큼 민다. 시계는 가짜다 — terminal_idle 한 번에 60초, sleep N 은 N초
LW="$W/lw"; rm -rf "$LW"; mkdir -p "$LW"
# $1 어느 대기(pr | repair), $2 USAGE_LIMIT_WAIT_SEC, $3 한도 화면이 평소로 돌아오는 시각(빈 값이면 안 돌아옴 — 그 뒤 워커는 일하는 중),
# 환경변수 PR_AT(PR 이 열리는 시각), ACTIVE_FROM(세션 기록이 갱신되기 시작하는 시각), DL(대기에 준 마감, 시작 기준 초 — 기본 600),
# PRIOR(이 티켓에서 앞서 기다린 초)
# → "종료 코드|종류|사유|PR|부모가 읽은 기다린 초|끝난 시각" (로그 $LW/log, 경고 $LW/warns, 알림 $LW/notify)
limit_case() {
  (cd "$W" && LW="$LW" WHICH="$1" CAP="$2" BACK_AT="${3:-}" UL_RE="$CLAUDE_UL_RE" BG_RE="$CLAUDE_BG_RE" LIMIT_S="$LIMIT_A" WORK_S="$WORK_S" bash -c '
    set -euo pipefail
    echo 0 > "$LW/clock"; : > "$LW/warns"; : > "$LW/stop"; : > "$LW/log"; : > "$LW/notify"; : > "$LW/out"
    source fn.sh
    now() { cat "$LW/clock"; }
    back() { [[ -n "$BACK_AT" && $(now) -ge $BACK_AT ]]; }
    date() { if [[ "${1:-}" == +%s ]]; then echo $(( 1700000000 + $(now) )); else command date "$@"; fi; }
    sleep() { echo $(( $(now) + $1 )) > "$LW/clock"; }
    log() { local l=""; case "${1:-}" in title|step|ok|warn|err) [[ $# -lt 2 ]] || { l="$1"; shift; } ;; esac
      if [[ "$l" == warn ]]; then echo "$*" >> "$LW/warns"; else echo "$*" >> "$LW/log"; fi; }
    notify() { printf "%s|%s|%s\n" "$1" "$2" "${3:-}" >> "$LW/notify"; }
    idle_wait_ms() { echo 60000; }; send_prompt() { :; }; progress_check() { :; }; progress_dirty() { :; }; pr_settle() { :; }
    terminal_idle() { echo $(( $(now) + 60 )) > "$LW/clock"; ! back; }   # 한도 화면 동안 idle, 돌아온 뒤에는 일하는 중
    terminal_tail() { if back; then printf "%s\n" "$WORK_S"; else printf "%s\n" "$LIMIT_S"; fi; }
    open_pr_for() { [[ -z "${PR_AT:-}" || $(now) -lt $PR_AT ]] || echo 77; }
    pr_created_epoch() { date +%s; }; pr_head_sha() { echo aaa1111; }
    session_active_recently() { SESSION_LOG_AGE=1; [[ -n "${ACTIVE_FROM:-}" && $(now) -ge $ACTIVE_FROM ]]; }
    USAGE_LIMIT_REGEX="$UL_RE"; PERMISSION_PROMPT_REGEX="Do you want to proceed\\?"; PROMPT_STALL_SEC=300; BACKGROUND_WAIT_REGEX="$BG_RE"; BACKGROUND_WAIT_SEC=900
    USAGE_LIMIT_WAIT_SEC="$CAP"; AGENT=claude; WT_PATH=""; PROGRESS_SEC=0; REPAIR_SETTLE_SEC=300; CUR_N=7; BACKEND_NAME=x
    STARTUP_GRACE_SEC=0; IDLE_RECHECK_SEC=30; IDLE_STRIKES=3; SESSION_LOG_FRESH_SEC=30
    IDLE_FP_FILE="$(mktemp)"; LIMIT_WAIT_FILE="$(mktemp)"; WAIT_STOP_FILE="$LW/stop"; rc=0
    [[ -z "${PRIOR:-}" ]] || echo "$PRIOR" >> "$LIMIT_WAIT_FILE"   # 이 티켓에서 앞서 기다린 초
    case "$WHICH" in
      pr) bg_wait wait_for_pr 7 h $(( $(date +%s) + ${DL:-600} )) > "$LW/out" || rc=$? ;;
      repair) repair h "고쳐라" $(( $(date +%s) + ${DL:-600} )) 77 || rc=$? ;;
    esac
    wait_stop_read
    echo "$rc|$WAIT_STOP_KIND|$WAIT_STOP_REASON|$(cat "$LW/out")|$(limit_wait_sec)|$(now)"; rm -f "$IDLE_FP_FILE" "$LIMIT_WAIT_FILE"')
}
LW_LINE="You've reached your Fable limit · resets 3pm (Asia/Seoul)"
lw_started() { grep -cxF "#7: worker hit the usage limit (${LW_LINE}) — waiting up to $1 for it to resume" "$LW/warns" || true; }
# 1) 기다림 → 한도가 풀려(화면이 평소로) 워커가 이어 감 → PR. 한도는 t=90 에 잡혀 t=3630 에 풀린다(3540초). 마감(600초)은 그만큼 밀려 PR(t=4000)을 받는다
out="$(PR_AT=4000 limit_case pr 10800 3600)"
[[ "$out" == "0|||77|3540|4050" && "$(lw_started 3h)" == 1 ]] || fail "한도 대기 뒤 이어 간 워커의 PR 을 받아야(마감은 기다린 만큼 밀림): $out $(cat "$LW/warns")"
[[ "$(cat "$LW/notify")" == "Ticket loop waiting — usage limit|#7: worker hit the usage limit (${LW_LINE}) — waiting up to 3h for it to resume|wait" ]] || fail "한도 대기 시작 알림: $(cat "$LW/notify")"
grep -qxF "#7: the worker resumed after 59m of the usage-limit wait (the limit message left the screen) — back to the usual wait" "$LW/log" || fail "이어 간 로그 줄: $(cat "$LW/log")"
! grep -q 'worker idle, no PR' "$LW/warns" || fail "한도 대기 중·뒤에 idle strike 를 셈: $(cat "$LW/warns")"
# 같은 대기를 마감 밀기 없이 했다면 t=3630 에 타임아웃(2)이다 — 위 기대값이 마감 밀기를 가른다
out="$(PR_AT=4000 limit_case pr 0 3600)"; [[ "$out" == "1|usage_limit|worker hit the usage limit: ${LW_LINE}||0|90" && ! -s "$LW/notify" ]] || fail "USAGE_LIMIT_WAIT_SEC=0 이면 지금처럼 바로 usage_limit 여야: $out"
# 2) 상한을 넘기면 usage_limit(수습 없음 — 호출부 screen_stop_check)로 멈추고 사유에 기다린 시간이 들어간다
out="$(limit_case pr 300)"; [[ "$out" == "1|usage_limit|worker hit the usage limit: ${LW_LINE} (waited 5m)||300|390" && "$(lw_started 5m)" == 1 ]] || fail "상한을 넘긴 한도 대기: $out"
# 상한은 티켓 전체에 한 번이다 — 앞서 기다린 초가 있으면 남은 만큼만 기다리고, 다 썼으면 기다리지 않는다. 사유의 시간은 티켓 전체다.
# 이어 감 신호가 거짓이어도(한도 줄이 잠깐 밀려남 등) 대기마다 상한·마감 밀기가 처음부터 시작되어 티켓이 끝없이 머물지 않게
out="$(PRIOR=240 limit_case pr 300)"; [[ "$out" == "1|usage_limit|worker hit the usage limit: ${LW_LINE} (waited 5m)||300|150" && "$(lw_started 1m)" == 1 ]] || fail "앞서 기다린 초를 상한에 더하지 않음: $out $(cat "$LW/warns")"
out="$(PRIOR=300 limit_case pr 300)"; [[ "$out" == "1|usage_limit|worker hit the usage limit: ${LW_LINE} (waited 5m)||300|90" && ! -s "$LW/notify" ]] || fail "상한을 다 쓴 티켓이 또 기다림: $out"
# 3) 세션 기록이 갱신되면(화면에 한도 문구가 남아도) 이어 간 것이다 — 그 뒤 마감도 밀린다(600 + 960, 바퀴마다 120초라 1650 에 끝)
out="$(ACTIVE_FROM=1000 limit_case pr 10800)"; [[ "$out" == "2||||960|1650" ]] || fail "세션 기록 갱신으로 이어 간 경우: $out"
grep -qF "resumed after 16m of the usage-limit wait (the session log was written 1s ago)" "$LW/log" || fail "세션 기록으로 이어 간 로그 줄: $(cat "$LW/log")"
# 4) 기다리는 중 PR 이 열리면 끝 — 바로 PR 을 받는다
out="$(PR_AT=500 limit_case pr 10800)"; [[ "$out" == "0|||77|420|510" ]] && grep -qF "(a PR opened)" "$LW/log" || fail "한도 대기 중 열린 PR: $out $(cat "$LW/log")"
# 5) 수리 대기(repair)도 같은 경로 — 이어 간 뒤 새 커밋이 없으면 밀린 마감(600 + 3540)에 끝난다. 상한을 넘기면 usage_limit
out="$(limit_case repair 10800 3600)"; [[ "$out" == "1||||3540|4140" && "$(lw_started 3h)" == 1 ]] || fail "수리 대기 중 한도 → 이어 감 → 밀린 마감: $out"
out="$(limit_case repair 300)"; [[ "$out" == "0|usage_limit|worker hit the usage limit: ${LW_LINE} (waited 5m)||300|360" ]] || fail "수리 대기 중 한도 상한: $out"
# 기다린 초는 단계 합에서 빠진다(phase — 리포트의 구현·수리 몫이 늘어 보이지 않게) — 열린 단계 동안 쌓인 만큼
out="$(cd "$W" && bash -c 'set -euo pipefail; source fn.sh; eval "$(sed -n "/^PH_NAME=/p; /^phase() {/,/^}/p" "$1")"
  LIMIT_WAIT_FILE="$(mktemp)"; PH_AT=1000; PH_WAITED=0
  phase impl 1000; limit_wait_add 300; phase "" 2000; phase repair 2000; phase "" 2500; limit_wait_add 60; phase ci 2500; phase "" 2600
  echo "$PH_IMPL $PH_REPAIR $PH_CI $(limit_wait_sec)"; rm -f "$LIMIT_WAIT_FILE"' _ "$KIT/files/scripts/ticket-loop.sh")"
[[ "$out" == "700 500 100 360" ]] || fail "한도 대기 시간이 단계 합에서 빠지지 않음(열린 단계 동안 쌓인 것만): $out (기대 700 500 100 360)"
# 티켓 마감 = 시작 + TICKET_TIMEOUT_SEC + 기다린 초. run_ticket 은 대기마다 그 값을 넘기고, 타임아웃 사유에 기다린 시간을 적는다
out="$(cd "$W" && bash -c 'set -euo pipefail; source fn.sh; eval "$(sed -n "/^ticket_deadline() /p; /^limit_wait_note() /p" "$1")"
  CUR_STARTED=1000; TICKET_TIMEOUT_SEC=14400; LIMIT_WAIT_FILE="$(mktemp)"; a="$(ticket_deadline)|$(limit_wait_note)"
  limit_wait_add 3600; limit_wait_add 1500; echo "$a $(ticket_deadline)|$(limit_wait_note)"; rm -f "$LIMIT_WAIT_FILE"' _ "$KIT/files/scripts/ticket-loop.sh")"
[[ "$out" == "15400| 20500| + 1h 25m waiting for the usage limit" ]] || fail "ticket_deadline·limit_wait_note: $out"
rt="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh")"
grep -qF 'bg_wait wait_for_pr "${n}" "${handle}" "$(ticket_deadline)"' <<<"$rt" && grep -qF '"$(ticket_deadline)" "${pr}"' <<<"$rt" \
  && grep -qF 'repair_ci "${n}" "${pr}" "${handle}" "$(ticket_deadline)"' <<<"$rt" \
  && ! grep -q 'local deadline=' <<<"$rt" && grep -qF 'ticket timed out (${TICKET_TIMEOUT_SEC}s$(limit_wait_note))' <<<"$rt" \
  && grep -qF 'LIMIT_WAIT_FILE="$(mktemp' <<<"$rt" || fail "run_ticket 이 대기마다 ticket_deadline 을 넘기지 않거나 기다린 초 파일을 만들지 않음"
grep -qF -- '--argjson limitwait "$(limit_wait_sec)"' "$KIT/files/scripts/ticket-loop.sh" && grep -qF '{usage_limit_wait_sec: $limitwait}' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "티켓 기록에 usage_limit_wait_sec 가 없음"
echo "ok  사용량 한도는 USAGE_LIMIT_WAIT_SEC 까지 기다려 이어 감(#12 — PR·수리 대기, 화면·세션 기록·PR 로 이어 감을 알아챔, 상한·0, 마감 밀기, 단계 합에서 뺌)"

# 터미널에 닿지 못해 멈출 때(#61): 사유가 원인(앱이 N초 응답하지 않음·앱 없음·터미널 없음)을 가르고, 워커가 루프 밖에서 PR 을 열 수 있으니 다시
# 돌리기 전에 보라는 안내를 싣는다. 앱이 살아 있는데 "app closed?"라고 추측하지 않는다. 수리 대기(repair)는 진짜로 돌려 die 문장을 고정한다 —
# 백엔드 대기 대역이 원인을 남기고 3 을 돌려준다. PR 대기·수습 판정 대기는 같은 구절을 쓰는지 배선으로 본다
lost_case() {   # $1 원인(unresponsive | app | terminal), $2 응답 없음이 이어진 초 → die 줄
  (cd "$W" && KIND="$1" SECS="${2:-}" BK="$F/backend.sh" bash -c '
    set -euo pipefail
    source fn.sh; BACKEND=cmux; source "$BK"
    REACH_STATE_DIR="$(mktemp -d)"; CUR_N=7; PROGRESS_SEC=0
    log() { :; }; idle_wait_ms() { echo 1; }; send_prompt() { :; }; pr_head_sha() { echo aaa1111; }; die() { echo "die $*"; exit 9; }
    terminal_idle() { reach_lost h "$KIND" "$SECS"; return 3; }
    repair h "고쳐라" $(( $(date +%s) + 60 )) 77') || true
}
LOST_NOTE="The worker may keep running outside the loop and open or update a PR — check for one before you rerun (the loop does not take over an open PR)."
out="$(lost_case unresponsive 612)"; [[ "$out" == "die #7: cannot reach cmux terminal h while repairing PR #77: the cmux app has not responded for 612s, though its process is still running. $LOST_NOTE" ]] \
  || fail "수리 대기: 앱이 응답하지 않아 멈춘 사유: $out"
out="$(lost_case app)"; [[ "$out" == "die #7: cannot reach cmux terminal h while repairing PR #77: the cmux app is not running. $LOST_NOTE" ]] || fail "수리 대기: 앱이 없어 멈춘 사유: $out"
out="$(lost_case terminal)"; [[ "$out" == "die #7: cannot reach cmux terminal h while repairing PR #77: the terminal no longer exists. $LOST_NOTE" ]] || fail "수리 대기: 터미널이 없어 멈춘 사유: $out"
RT="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh")"
grep -qF '[[ $rc -ne 3 ]] || die "#${n}: cannot reach ${BACKEND_NAME} terminal ${handle}: $(terminal_lost_why "${handle}"). The worktree is still on disk. $(terminal_lost_note worker)"' <<<"$RT" \
  || fail "PR 대기(run_ticket)의 터미널 끊김 사유가 원인·안내를 싣지 않음"
grep -qF '3) why="lost the session terminal: $(terminal_lost_why "$t_handle"). $(terminal_lost_note "triage session")"' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "수습 판정 대기(triage)의 터미널 끊김 사유가 원인·안내를 싣지 않음"
! grep -qF 'app closed?)' "$KIT/files/scripts/ticket-loop.sh" || fail "멈춤 사유에 아직 '(… app closed?)' 추측이 있다"
for f in wait_for_pr repair wait_for_verdict; do
  sed -n "/^${f}() {/,/^}/p" "$KIT/files/scripts/ticket-loop.sh" | sed -n '2,4p' | grep -qF 'reach_reset "$handle"' || fail "${f} 가 시작할 때 앞 대기의 응답 없음 시각을 지우지 않음(reach_reset)"
done
grep -q '^  REACH_STATE_DIR="$(mktemp -d ' "$KIT/files/scripts/ticket-loop.sh" && grep -qF '[[ -z "${REACH_STATE_DIR:-}" ]] || rm -rf "$REACH_STATE_DIR"' <(sed -n '/^on_exit() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh") \
  || fail "REACH_STATE_DIR 를 잠금을 잡을 때 만들고 on_exit 에서 지우지 않음"
echo "ok  터미널 끊김 사유(#61 — 원인 셋, 열린 PR 안내, 대기마다 응답 없음 시각을 새로)"

# #74: idle 신호 없이(cmux lifecycle 빈 값 + 화면 읽힘) 세션 기록·워크트리·화면이 STALL_SEC 동안 그대로면 정체 — 워커에게 한 번 알리고, 그 뒤에도
# 그대로면 worker_no_pr 로 멈춘다. 2026-11 실측 rental-portal #976(키트 0.9.31, cmux 0.65.2): 끝나지 않는 headless Chrome 스크립트를 백그라운드로 띄운
# 워커가 "2 shells still running" 화면으로 3시간 31분 그대로였고, 루프는 티켓 제한 시간(14400s)에 멈췄다.
# 시계는 가짜다 — terminal_idle 한 번(늘 idle 아님, PROGRESS_SEC=300)에 300초, sleep N 은 N초. 세션 기록·워크트리는 진짜 파일(진짜 git 저장소)이다
STL="$W/stall"; rm -rf "$STL"; mkdir -p "$STL"
git -C "$STL" init -q wt && echo base > "$STL/wt/a.txt" && echo keep > "$STL/wt/b.txt" && echo '*.log' > "$STL/wt/.gitignore"
git -C "$STL/wt" add -A && git -C "$STL/wt" -c user.name=t -c user.email=t@t commit -qm init && STL_INIT="$(git -C "$STL/wt" rev-parse HEAD)"
sed -n '/^progress_dirty() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$STL/pd.sh"   # 진짜 것 — 다른 검사는 fn.sh 앞에서 가짜를 둔다
grep -q '^progress_dirty() {' "$STL/pd.sh" || fail "progress_dirty 를 찾지 못함"
# $1 어느 대기(pr | repair), 환경변수 EV("시각:종류 …" — screen 화면이 바뀜, edit 변경 파일 a.txt 를 또 고침(목록은 그대로), ignored 무시 파일만 바뀜,
# session 세션 기록이 갱신됨, commit 커밋), STALL(STALL_SEC, 기본 1800), SCREEN(화면, 기본 BG_S2), AG(AGENT, 기본 claude), DL(마감, 기본 14400), GRACE(STARTUP_GRACE_SEC, 기본 400),
# PSTALL(PROMPT_STALL_SEC, 기본 300), SEND_RC(알림 전송의 종료 코드, 기본 0 — 1 이면 입력에 초안이 있어 거부된 것)
# → "종료 코드|종류|사유|알림 수|끝난 시각" (로그 $STL/log, 경고 $STL/warns, 보낸 알림 $STL/sent)
stall_case() {
  (cd "$W" && STL="$STL" INIT="$STL_INIT" WHICH="$1" UL_RE="$CLAUDE_UL_RE" BG_RE="$CLAUDE_BG_RE" SCREEN="${SCREEN:-$BG_S2}" bash -c '
    set -euo pipefail
    echo 0 > "$STL/clock"; echo 0 > "$STL/scnt"; : > "$STL/warns"; : > "$STL/stop"; : > "$STL/log"; : > "$STL/sent"; : > "$STL/out"
    git -C "$STL/wt" reset -q --hard "$INIT"; git -C "$STL/wt" clean -qfdx; echo dirty > "$STL/wt/a.txt"   # 커밋 안 된 변경 파일 하나 — 목록은 내내 그대로
    export TZ=UTC
    source fn.sh; source "$STL/pd.sh"
    B=1699920000   # 2023-11-14 00:00:00 UTC — 사유의 시각이 HH:MM:SS 그대로 읽힌다
    now() { cat "$STL/clock"; }
    date() { if [[ "${1:-}" == +%s ]]; then echo $(( B + $(now) )); else command date "$@"; fi; }
    stamp() { local e=$(( B + $1 )); touch -d "@$e" "$SJ" 2>/dev/null || touch -t "$(command date -r "$e" +%Y%m%d%H%M.%S)" "$SJ"; }
    tick() { local from to e t; from="$(now)"; to=$(( from + $1 )); echo "$to" > "$STL/clock"
      for e in ${EV:-}; do t="${e%%:*}"; [[ $t -gt $from && $t -le $to ]] || continue
        case "${e#*:}" in
          screen) echo $(( $(cat "$STL/scnt") + 1 )) > "$STL/scnt" ;;
          edit) echo "edit $t" >> "$STL/wt/a.txt" ;;
          ignored) echo "$t" >> "$STL/wt/run.log" ;;
          session) stamp "$to" ;;
          commit) git -C "$STL/wt" -c user.name=t -c user.email=t@t commit -qam "c$t"; echo "dirty $t" > "$STL/wt/a.txt" ;;
        esac
      done; }
    sleep() { tick "$1"; }
    log() { local l=""; case "${1:-}" in title|step|ok|warn|err) [[ $# -lt 2 ]] || { l="$1"; shift; } ;; esac
      if [[ "$l" == warn ]]; then echo "$*" >> "$STL/warns"; else echo "$*" >> "$STL/log"; fi; }
    notify() { :; }; idle_wait_ms() { echo 300000; }; send_prompt() { :; }; progress_check() { :; }; pr_settle() { :; }
    terminal_idle() { tick 300; return 1; }   # lifecycle 빈 값 + 화면 읽힘 — 백엔드 idle 대기가 상한으로 돌아온다
    terminal_tail() { printf "%s\n  ⎿  v%s\n" "$SCREEN" "$(cat "$STL/scnt")"; }
    # 알림 프롬프트: 입력이 화면에 찍히고 세션 기록에 사용자 메시지가 들어간다 — 그것만으로는 진행이 아니다
    backend_send() { [[ "${SEND_RC:-0}" -eq 0 ]] || return 1; printf "%s\n" "$2" >> "$STL/sent"; echo $(( $(cat "$STL/scnt") + 1 )) > "$STL/scnt"; stamp "$(( $(now) + 1 ))"; }
    dim_lines() { cat >/dev/null; }
    open_pr_for() { :; }; pr_created_epoch() { :; }; pr_head_sha() { echo aaa1111; }
    USAGE_LIMIT_REGEX="$UL_RE"; PERMISSION_PROMPT_REGEX="Do you want to proceed\\?"; PROMPT_STALL_SEC="${PSTALL:-300}"; BACKGROUND_WAIT_REGEX="$BG_RE"; BACKGROUND_WAIT_SEC=900
    USAGE_LIMIT_WAIT_SEC=0; AGENT="${AG:-claude}"; PROGRESS_SEC=300; REPAIR_SETTLE_SEC=300; CUR_N=7; BACKEND_NAME=x
    [[ "$AGENT" == claude ]] || { USAGE_LIMIT_REGEX=""; PERMISSION_PROMPT_REGEX=""; BACKGROUND_WAIT_REGEX=""; }   # codex 프리셋
    STARTUP_GRACE_SEC="${GRACE:-400}"; IDLE_RECHECK_SEC=30; STALL_SETTLE_SEC=10; IDLE_STRIKES=3; SESSION_LOG_FRESH_SEC=30; STALL_SEC="${STALL:-1800}"
    WT_PATH="$STL/wt"; PROG_WT="$STL/wt"; CLAUDE_CONFIG_DIR="$STL/cfg"; rm -rf "$STL/cfg"
    SJ="$(claude_project_dir "$WT_PATH")/s1/subagents/agent-a.jsonl"; mkdir -p "$(dirname "$SJ")"; echo "{}" > "$SJ"; stamp 0
    IDLE_FP_FILE="$(mktemp)"; LIMIT_WAIT_FILE="$(mktemp)"; WAIT_STOP_FILE="$STL/stop"; rc=0
    case "$WHICH" in
      pr) bg_wait wait_for_pr 7 h $(( $(date +%s) + ${DL:-14400} )) > "$STL/out" || rc=$? ;;
      repair) repair h "고쳐라" $(( $(date +%s) + ${DL:-14400} )) 77 || rc=$? ;;
    esac
    wait_stop_read
    echo "$rc|$WAIT_STOP_KIND|$WAIT_STOP_REASON|$(grep -c . "$STL/sent" || true)|$(now)"; rm -f "$IDLE_FP_FILE" "$LIMIT_WAIT_FILE"')
}
nudges() { grep -c -- '— nudging worker$' "$STL/warns" || true; }
# 1) 아무것도 바뀌지 않음: 기동 유예(400초)가 끝난 뒤 첫 바퀴 t=600 부터 시계를 잰다 → t=2400 에 알림(로그 한 줄, 괄호는 화면의 백그라운드 셸 줄) → 10초 뒤(STALL_SETTLE_SEC)
#    기준을 다시 잡고(t=2410, 알림이 찍은 화면·세션 기록은 진행이 아니다) → t=4210 에 PR 없이 멈춘다. 사유에 알린 시각·마지막 진행 시각·백그라운드 셸 줄
for w in "pr 1" "repair 0"; do   # 어느 대기, 멈출 때의 종료 코드(PR 대기는 PR 없이 멈춤, 수리 대기는 끝 — 호출부가 screen_stop_check 로 멈춘다)
  read -r which s_rc <<<"$w"
  out="$(stall_case "$which")"
  [[ "$out" == "$s_rc|worker_no_pr|worker stalled (no session/worktree/screen change for 30m, nudged at 00:40:00, last progress 00:10:00; 2 shells still running)|1|4210" ]] \
    || fail "$which: 정체 → 알림 한 번 → 그대로면 worker_no_pr: $out $(cat "$STL/warns")"
  grep -qxF '#7: no progress for 30m (2 shells still running) — nudging worker' "$STL/warns" || fail "$which: 알림 로그 줄: $(cat "$STL/warns")"
  # 워커 화면 꼬리는 멈출 때 루프 로그에 한 번 — PR 대기는 run_ticket 이 찍고(여기서는 안 찍음), 수리 대기는 repair 가 찍는다(호출부가 바로 멈춘다)
  [[ "$(grep -c 'worker output tail' "$STL/warns" || true)" == "$(( 1 - s_rc ))" ]] || fail "$which: 멈출 때 워커 화면 꼬리 줄: $(cat "$STL/warns")"
  grep -q '진행이 30분째 없다' "$STL/sent" && grep -q '백그라운드 작업' "$STL/sent" && grep -q 'PR 본문' "$STL/sent" && [[ "$(wc -l < "$STL/sent")" -eq 1 ]] \
    || fail "$which: 알림 프롬프트(한 줄, 진행 없음 N분·백그라운드 출력 확인·못 하면 PR 본문에): $(cat "$STL/sent")"
  # 2) 알린 뒤 세 신호 중 하나라도 바뀌면 멈추지 않는다 — 시계를 새로 재고(t=2710), 다시 STALL_SEC 그대로면 두 번째 알림(t=4510), 그 뒤 그대로면 t=6320 에 멈춘다
  for k in screen edit session commit; do
    out="$(EV="2500:$k" stall_case "$which")"; [[ "$out" == "$s_rc|worker_no_pr|worker stalled (no session/worktree/screen change for 30m, nudged at 01:15:10, last progress 00:45:10; 2 shells still running)|2|6320" ]] \
      || fail "$which: 알린 뒤 ${k} 이 바뀌면 정체 구간이 끝나고 다음 구간에 다시 알려야: $out"
  done
done
# 알림 20초 뒤의 반응(출력을 보고 다시 기다림 — 세션 기록만 바뀜)도 진행이다 — 기준은 STALL_SETTLE_SEC(10초) 뒤에 잡으므로 묻히지 않는다
out="$(EV="2420:session" stall_case pr)"; [[ "$out" == "1|worker_no_pr|"*"|2|6320" ]] || fail "알림 직후의 반응을 기준에 묻어 멈춤: $out"
# 알림이 거부되면(입력에 초안 — cmux paste --submit) 경고 한 줄 뒤 알린 것으로 치고, 사유가 거부를 적는다
out="$(SEND_RC=1 stall_case pr)"
[[ "$out" == "1|worker_no_pr|worker stalled (no session/worktree/screen change for 30m, nudge not accepted at 00:40:00, last progress 00:10:00; 2 shells still running)|0|4210" ]] \
  && grep -qxF '#7: the nudge was not accepted (terminal h)' "$STL/warns" || fail "거부된 알림: $out $(cat "$STL/warns")"
# 3) 같은 파일만 계속 고치는 워커(변경 파일 목록은 그대로)는 정체가 아니다 — 알림 없이 마감까지. 무시 파일만 바뀌는 것은 진행이 아니다
out="$(EV="900:edit 1800:edit 2700:edit 3600:edit 4500:edit" DL=5000 stall_case pr)"; [[ "$out" == "2|||0|5100" ]] || fail "같은 파일을 계속 고치는 워커를 정체로 봄: $out"
out="$(EV="900:ignored 1800:ignored 2700:ignored 3600:ignored" stall_case pr)"; [[ "$out" == "1|worker_no_pr|worker stalled "*"|1|4210" ]] || fail "무시 파일의 변화를 진행으로 셈: $out"
# 4) 화면이 바뀌지 않아도 세션 기록이 갱신되면 진행이다(claude). codex 는 세션 기록을 보지 않는다 — 워크트리·화면만. 백그라운드 셸 줄이 없으면 괄호째 뺀다
out="$(EV="900:session 1800:session 2700:session 3600:session" DL=5000 stall_case pr)"; [[ "$out" == "2|||0|5100" ]] || fail "세션 기록 갱신을 진행으로 세지 않음: $out"
out="$(AG=codex EV="900:session 1800:session 2700:session 3600:session" stall_case pr)"
[[ "$out" == "1|worker_no_pr|worker stalled (no session/worktree/screen change for 30m, nudged at 00:40:00, last progress 00:10:00)|1|4210" ]] && grep -qxF '#7: no progress for 30m — nudging worker' "$STL/warns" \
  || fail "codex: 세션 기록 없이 워크트리·화면으로 재고, 백그라운드 줄이 없으면 괄호째 빼야: $out $(cat "$STL/warns")"
# 5) 화면이 사용량 한도·확인 창이면 정체로 다루지 않는다 — 그쪽 규칙이 맡는다(한도는 idle 이 아니면 기다릴 뿐, 확인 창은 PROMPT_STALL_SEC 체류로 멈춤)
out="$(SCREEN="$LIMIT_A" STALL=300 DL=3000 stall_case pr)"; [[ "$out" == "2|||0|3000" ]] || fail "한도 화면에 알림을 보냄: $out"
out="$(SCREEN="$PROMPT_S" STALL=120 GRACE=0 PSTALL=900 stall_case pr)"; [[ "$out" == "1|worker_no_pr|worker is waiting at a confirmation prompt: Do you want to proceed? (screen unchanged for 900s)|0|1200" ]] || fail "확인 창 화면에 알림을 보냄: $out"
# 6) STALL_SEC=0 이면 감지하지 않는다 — 전처럼 마감까지(로그·알림 없음)
out="$(STALL=0 DL=5000 stall_case pr)"; [[ "$out" == "2|||0|5100" && ! -s "$STL/warns" ]] || fail "STALL_SEC=0 인데 정체를 감지함: $out $(cat "$STL/warns")"
out="$(STALL=0 DL=5000 stall_case repair)"; [[ "$out" == "1|||0|5100" && ! -s "$STL/warns" ]] || fail "repair: STALL_SEC=0 인데 정체를 감지함: $out $(cat "$STL/warns")"
# 호출부(screen_stop_check): 정체 멈춤은 worker_no_pr 수습(진단만) 뒤 멈추고, 수리 대기면 사유에 PR 번호가 실린다. 확인 창과 달리 "답하지 않는다"가 아니라
# 백그라운드 작업을 끄지 않는다고 적는다
ST_R='worker stalled (no session/worktree/screen change for 30m, nudged at 00:32:00, last progress 00:02:00; 2 shells still running)'
out="$(stopchk_case "worker_no_pr"$'\t'"${ST_R}" " while repairing PR #34")"
[[ "$out" == "triage|worker_no_pr|#7: ${ST_R} while repairing PR #34. The loop sends one nudge and does not stop the worker's background jobs — check the issue-7 worktree in cmux. ${LOST_NOTE}"$'\n'"die|worker_no_pr|#7: ${ST_R} while repairing PR #34. The loop sends one nudge and does not stop the worker's background jobs — check the issue-7 worktree in cmux. ${LOST_NOTE} — triage (project): stuck on rm" ]] \
  || fail "screen_stop_check: 정체 멈춤은 worker_no_pr 수습 뒤 PR 번호를 실어 멈춰야: $out"
# 배선: 두 대기의 idle 아님 가지가 screen_check 바로 뒤에 stall_check 를 부르고, 대기가 시작할 때(그리고 한도 대기에서 돌아올 때) 상태를 비운다. 수습 대기는 보지 않는다
for f in wait_for_pr repair; do
  body="$(sed -n "/^${f}() {/,/^}/p" "$KIT/files/scripts/ticket-loop.sh")"
  grep -A1 -F '! screen_check "${handle}" worker 0 ||' <<<"$body" | grep -qF 'stall_check "' && [[ "$(grep -c 'stall_reset' <<<"$body")" -ge 2 ]] || fail "${f} 가 idle 아님 가지에서 stall_check 를 부르지 않거나 상태를 비우지 않음"
done
! sed -n '/^wait_for_verdict() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" | grep -q 'stall_' || fail "수습 대기(wait_for_verdict)가 정체 감지를 본다"
echo "ok  정체 감지(#74 — 세션 기록·워크트리 내용·화면이 STALL_SEC 그대로면 알림 한 번, 그 뒤 그대로면 worker_no_pr, 알림이 만든 변화는 진행 아님, 수리 대기도 같음)"

# CI 수리(repair_ci): 수리 뒤 head 가 바뀌면 0(충돌·CI 확인부터 다시), 그대로면 CI 를 한 번 더 보고 통과면 0, 실패면 1(호출부가 멈춘다).
# 2026-10-21 rental-portal #258: 러너 설치 경합으로 실패한 job 을 워커가 `gh run rerun --failed` 로만 다시 돌려 1분 뒤 통과했는데,
# 0.9.4 까지는 head 가 그대로라 "no new commit was pushed after the repair" 로 멈췄다
sed -n '/^repair_ci() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$W/rci.sh"
grep -q '^repair_ci() {' "$W/rci.sh" || fail "repair_ci 를 찾지 못함"
rci_case() {  # $1 수리 뒤 head(수리 전은 aaa1111), $2 ci_passed 종료 코드, $3 repair 종료 코드 → "종료 코드|ci_passed 호출 수|경고 수|단계(빈 단계는 _)"
  (cd "$W" && NEWHEAD="$1" CRC="$2" RRC="${3:-0}" HC="$W/rhc" bash -c '
    set -euo pipefail
    echo 0 > "$HC"; n_ci=0; warns=0; phases=""
    phase() { phases+="${1:-_} "; }
    repair() { [[ "$1" == h && "$4" == 77 ]] || { echo "repair args: $*"; exit 8; }; return "$RRC"; }
    pr_head_sha() { local c; c=$(( $(cat "$HC") + 1 )); echo "$c" > "$HC"; [[ "$1" == 77 ]] || exit 8; [[ $c -eq 1 ]] && echo aaa1111 || echo "$NEWHEAD"; }
    ci_passed() { [[ "$1" == 77 ]] || exit 8; n_ci=$((n_ci + 1)); return "$CRC"; }
    log() { [[ "$1" != warn ]] || warns=$((warns + 1)); }
    die() { echo "die $*"; exit 9; }
    screen_stop_check() { [[ "$1" == 7 && "$2" == " while repairing PR #77" ]] || { echo "screen_stop_check args: $*"; exit 8; }; }
    source rci.sh
    rc=0; repair_ci 7 77 h $(( $(date +%s) + 60 )) || rc=$?
    echo "$rc|$n_ci|$warns|${phases% }"')
}
[[ "$(rci_case bbb2222 1)" == "0|0|0|repair _" ]] || fail "repair_ci: 새 커밋이 있으면 CI 를 다시 보지 않고 0 이어야: $(rci_case bbb2222 1)"
[[ "$(rci_case aaa1111 0)" == "0|1|1|repair _ ci _" ]] || fail "repair_ci: 새 커밋 없이 CI 가 통과(재실행만 한 수리)했는데 계속하지 않음(#258): $(rci_case aaa1111 0)"
[[ "$(rci_case aaa1111 1)" == "1|1|1|repair _ ci _" ]] || fail "repair_ci: 새 커밋도 없고 CI 도 실패인데 멈춤(1)이 아님: $(rci_case aaa1111 1)"
out="$(rci_case aaa1111 0 1 || true)"; [[ "$out" == "die #7: timed out while repairing CI" ]] || fail "repair_ci: 수리 제한 시간이면 멈춰야: $out"
grep -qF 'if ! repair_ci "${n}" "${pr}" "${handle}" "$(ticket_deadline)"; then' "$KIT/files/scripts/ticket-loop.sh" \
  && grep -qF 'reason="#${n}: no new commit was pushed after the repair, and CI still fails"' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "CI 수리 호출부가 repair_ci 의 1 에서만 멈추지 않음"
! grep -q 'before="$(pr_head_sha "${pr}")"' <(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh") || fail "run_ticket 이 아직 head 비교만으로 수리 결과를 가른다"
grep -q 'prompt="PR #${pr} 의 CI가 실패했다.*코드와 무관하면 코드를 바꾸지 말고 \\`gh run rerun <run-id> --failed\\` 로 실패한 job만 다시 돌려라(push할 커밋이 없어도 된다)' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "CI 수리 프롬프트에 러너·네트워크 오류면 재실행만 하라는 안내가 없음"
echo "ok  CI 수리 뒤 새 커밋이 없으면 CI 를 다시 봄(재실행만 한 수리는 통과면 계속, 실패면 멈춤)"

# PR 생성 시각: GitHub 이 지금보다 늦은 시각을 주면 지금으로 자른다(#44 — 미국 서머타임이 끝나는 날 01:00–02:00 PDT 의 사건이 1시간
# 뒤로 온다). 그대로 쓰면 구현이 1시간 늘고 단계 시각이 미래로 밀려 CI·병합 뒤 검증이 0초가 된다. 1분 넘게 늦으면 경고, 몇 초는 조용히
sed -n '/^iso_epoch() /p; /^pr_created_epoch() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" > "$W/pce.sh"
grep -q '^pr_created_epoch() {' "$W/pce.sh" || fail "pr_created_epoch 를 찾지 못함"
pce_case() {  # $1 GitHub createdAt 이 지금에서 떨어진 초(빈 값이면 gh 실패) → "now|past|none|<차>|경고 수"
  (cd "$W" && OFF="$1" bash -c '
    set -euo pipefail
    warns=0; log() { [[ "$1" != warn ]] || { warns=$((warns + 1)); shift; echo "$*" > pce-warn.txt; }; }; fmt_epoch() { echo "$1"; }
    gh() { [[ "$*" == "pr view 587 --json createdAt -q .createdAt" && -n "$OFF" ]] || return 1; jq -rn --argjson e "$(( $(date +%s) + OFF ))" "\$e | todate"; }
    source pce.sh
    pr_created_epoch 587 > pce-out.txt; c="$(cat pce-out.txt)"
    if [[ -z "$c" ]]; then r=none; else d=$(( c - $(date +%s) ))
      if [[ $d -ge -2 && $d -le 0 ]]; then r=now; elif [[ $d -ge -102 && $d -le -98 ]]; then r=past; else r=$d; fi; fi
    echo "$r|$warns"')
}
[[ "$(pce_case 3600)" == "now|1" ]] || fail "PR 생성 시각이 1시간 미래면 지금으로 자르고 경고해야(#44): $(pce_case 3600)"
grep -qE '^PR #587: GitHub reports it created at [0-9]+, 3[56][0-9]{2}s from now — using now$' "$W/pce-warn.txt" || fail "미래 생성 시각 경고 문구: $(cat "$W/pce-warn.txt")"
[[ "$(pce_case 5)" == "now|0" ]] || fail "몇 초 미래(두 시계의 오차)는 경고 없이 지금으로 잘라야: $(pce_case 5)"
[[ "$(pce_case -100)" == "past|0" ]] || fail "지난 생성 시각은 그대로여야: $(pce_case -100)"
[[ "$(pce_case "")" == "none|0" ]] || fail "생성 시각을 못 읽으면 빈 값이어야: $(pce_case "")"
echo "ok  PR 생성 시각이 지금보다 늦으면 지금으로 자름(1분 넘으면 경고 — #44)"

# 기록: PR 을 알아채기까지(pr_pickup_sec) — 값이 있을 때만
sed -n '/^idle_fp_count() /p; /^record_ticket() {/,/^}/p; /^PH_NAME=/p; /^phase() {/,/^}/p; /^limit_wait_sec() /p' "$KIT/files/scripts/ticket-loop.sh" > "$W/rec.sh"
sed -n '/^claude_project_dir() /p; /^ticket_session_dirs() {/,/^}/p; /^session_tokens() {/,/^}/p; /^session_efforts() {/,/^}/p; /^report_tokens() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" >> "$W/rec.sh"
grep -q '^session_tokens() {' "$W/rec.sh" && grep -q '^report_tokens() {' "$W/rec.sh" || fail "토큰 함수(session_tokens·report_tokens)를 찾지 못함"
rec_case() {  # $1 CUR_PICKUP_SEC, [$2 source 뒤 덧붙일 설정] → 기록 한 줄
  (cd "$W" && P="$1" EXTRA="${2:-}" bash -c '
    set -euo pipefail
    spec_of_ticket() { echo 40; }; log() { :; }
    source rec.sh
    ROOT=/x; LOG_FILE=/x/.ticket-loop/loop.log; RECORDS_FILE="$PWD/rec.jsonl"; : > "$RECORDS_FILE"
    CUR_N=7; CUR_TITLE=t; CUR_PR=77; CUR_STARTED_ISO=s; CUR_STARTED=$(date +%s); CUR_CI_SEC=246; CUR_ROUND=0; CUR_MODEL=""; AGENT=claude; CUR_PICKUP_SEC="$P"
    CLAUDE_CONFIG_DIR="$PWD/no-claude"   # 사용자 세션 기록을 읽지 않게
    eval "$EXTRA"
    record_ticket merged; cat "$RECORDS_FILE"')
}
[[ "$(rec_case 638 | jq -c '[.pr_pickup_sec, .ci_sec]')" == "[638,246]" ]] || fail "기록에 pr_pickup_sec 가 없음: $(rec_case 638)"
[[ "$(rec_case "" | jq 'has("pr_pickup_sec")')" == false ]] || fail "PR 을 못 찾은 기록에 pr_pickup_sec 가 있음"
[[ "$(rec_case "" | jq -r .log)" == .ticket-loop/loop.log ]] || fail "기록에 이 실행의 로그(저장소 루트 기준)가 없음: $(rec_case "")"
[[ "$(rec_case "" | jq 'has("post_merge")')" == false ]] || fail "병합 뒤 검증을 정하지 않은 기록에 post_merge 가 있음"
# 병합 뒤 검증이 받은 env(#32) — 검증을 돌린 티켓에만. 스펙 완료는 번호 배열
[[ "$(rec_case "" 'POST_MERGE_RESULT="passed in 5s"; POST_MERGE_WHY=every; POST_MERGE_SPEC_COMPLETE="40 41"' | jq -c '[.post_merge_why, .post_merge_spec_complete]')" == '["every",[40,41]]' \
   && "$(rec_case "" 'POST_MERGE_RESULT="passed in 5s"; POST_MERGE_WHY=every; POST_MERGE_SPEC_COMPLETE=' | jq -c '[.post_merge_why, has("post_merge_spec_complete")]')" == '["every",false]' \
   && "$(rec_case "" 'POST_MERGE_RESULT="deferred (1/4 pending)"; POST_MERGE_WHY=; POST_MERGE_SPEC_COMPLETE=' | jq -c '[has("post_merge_why"), has("post_merge_spec_complete")]')" == '[false,false]' ]] \
  || fail "기록의 병합 뒤 검증 env: $(rec_case "" 'POST_MERGE_RESULT="passed in 5s"; POST_MERGE_WHY=every; POST_MERGE_SPEC_COMPLETE="40 41"')"
grep -q 'summary: wall-clock .*PR #${pr}${CUR_PICKUP_SEC:+ (picked up after ${CUR_PICKUP_SEC}s)}' "$KIT/files/scripts/ticket-loop.sh" || fail "요약 줄에 PR 을 알아채기까지가 없음"
# 사용량 한도를 기다린 초(#12) — 기다렸을 때만 usage_limit_wait_sec
[[ "$(rec_case "" 'LIMIT_WAIT_FILE="$(mktemp)"; echo 3540 >> "$LIMIT_WAIT_FILE"; echo 60 >> "$LIMIT_WAIT_FILE"' | jq .usage_limit_wait_sec)" == 3600 \
   && "$(rec_case "" | jq 'has("usage_limit_wait_sec")')" == false ]] || fail "기록의 usage_limit_wait_sec: $(rec_case "" 'LIMIT_WAIT_FILE="$(mktemp)"; echo 60 >> "$LIMIT_WAIT_FILE"')"
echo "ok  PR 을 알아채기까지(요약·기록)"

# 단계별 시간(구현·수리·CI·병합 뒤 검증): phase 는 지금 단계를 닫고 새 단계를 연다. 시각을 주면 그때로(PR 생성 시각으로 구현을 닫고
# 첫 CI 를 연다), 지금 단계가 시작된 때보다 이르면 그때로 당긴다(겹쳐 세지 않는다). 빈 단계는 세지 않는다
out="$(cd "$W" && bash -c 'set -euo pipefail; source rec.sh; PH_AT=1000
  phase impl 1010; phase "" 1100; phase ci 1100; phase "" 1150   # 구현 90(PR 1100에 열림), 첫 CI 는 PR 이 열린 때부터 50
  phase repair 1160; phase "" 1200; phase ci 1190; phase "" 1250  # 수리 40, 수리 뒤 CI 는 1190 을 1200 으로 당겨 50
  phase post 1300; phase "" 1340; phase impl 1400; phase "" 1390  # 검증 40, 거꾸로 간 시각은 0
  echo "$PH_IMPL $PH_REPAIR $PH_CI $PH_POST ${PH_NAME:-_} $PH_AT"')" || fail "phase 실행 실패: $out"
[[ "$out" == "90 40 100 40 _ 1400" ]] || fail "phase 단계 시간이 다름(구현 수리 CI 검증 단계 시각): $out"
# 기록: 네 값을 늘 남기고, 열린 단계(멈춘 때의 CI 등)는 기록하는 시각에 닫는다
rec="$(rec_case "" 'PH_IMPL=1800; PH_REPAIR=300; PH_CI=400; PH_POST=2700; PH_NAME=ci; PH_AT=$(( $(date +%s) - 20 ))')"
jq -e '.impl_sec == 1800 and .repair_sec == 300 and .ci_wait_sec >= 420 and .ci_wait_sec < 480 and .post_merge_sec == 2700' <<<"$rec" >/dev/null || fail "기록의 단계별 시간이 다름(열린 CI 단계를 닫아야): $rec"
[[ "$(rec_case "" | jq -c '[.impl_sec, .repair_sec, .ci_wait_sec, .post_merge_sec]')" == "[0,0,0,0]" ]] || fail "단계를 지나지 않은 기록의 단계별 시간이 0 이 아님: $(rec_case "")"
# run_ticket·repair 자리: 에이전트가 뜨면 구현, PR 생성 시각에 구현을 닫고 첫 CI 는 그 시각부터, 충돌 수리는 수리, PR 없이 멈추면
# 수습 전에 구현을 닫는다. 티켓마다 비운다
RT="$(sed -n '/^run_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh")"
grep -A1 '^  ensure_agent_started "${n}" "${handle}"$' <<<"$RT" | grep -qx '  phase impl' \
  && grep -qxF '  phase "" "$created"   # 구현은 PR이 열린 때까지(GitHub 시각)' <<<"$RT" \
  && grep -qF 'local round=0 state ci_from="$created"' <<<"$RT" \
  && grep -qF '    phase ci "$ci_from"; ci_from=""' <<<"$RT" \
  && grep -A1 '^    if ci_passed_at_head "${pr}"; then$' <<<"$RT" | grep -qx '      phase ""' \
  && grep -B1 'repair "${handle}" "PR #${pr} 이 ${BASE_BRANCH}과 충돌한다' <<<"$RT" | grep -qx '      phase repair' \
  && grep -A1 '^  if \[\[ $rc -ne 0 \]\]; then$' <<<"$RT" | grep -q '^    phase ""' \
  && grep -qxF '  PH_NAME=""; PH_AT="$started_at"; PH_IMPL=0; PH_REPAIR=0; PH_CI=0; PH_POST=0; PH_WAITED=0' <<<"$RT" \
  && sed -n '/^record_ticket() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh" | grep -q '^  phase ""' \
  || fail "run_ticket·record_ticket 의 단계 전환 자리가 다름"
echo "ok  단계별 시간(구현·수리·CI·병합 뒤 검증 — phase·기록·전환 자리)"

# 토큰: Claude Code 세션 기록(가짜 CLAUDE_CONFIG_DIR)에서 워커·서브에이전트·무인 수습 세션의 응답 usage 를 더한다. 같은 응답의 줄(같은
# message.id)은 한 번, 시작 시각 앞(앞선 시도)·끝 시각 뒤는 빼고, 다른 티켓(issue-70, loop-triage-70-…)은 넣지 않는다. 깨진 줄은 건너뛴다
TK="$W/tok"; WTD=/wt/o-r/worktrees; enc() { printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }
u() { printf '{"type":"assistant","timestamp":"%s","message":{"id":"%s","model":"claude-opus-5-5","usage":{"input_tokens":%s,"output_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s}}}\n' "$@"; }
mkdir -p "$TK/projects/$(enc "$WTD/issue-7")/s1/subagents" "$TK/projects/$(enc "$WTD/loop-triage-7-120000")" "$TK/projects/$(enc "$WTD/issue-70")" \
  "$TK/projects/$(enc "$WTD/loop-triage-70-120000")" "$TK/projects/$(enc /orca/ws/issue-7)"
{ u 2026-10-21T09:00:00.000Z m0 1000 1000 1000 1000   # 앞선 시도
  u 2026-10-21T10:00:01.000Z m1 1 10 100 1000; u 2026-10-21T10:00:01.500Z m1 1 10 100 1000   # 내용 블록 둘 — 한 번만
  echo '{"type":"user","timestamp":"2026-10-21T10:00:02Z","message":{"role":"user","content":"x"}}'; echo 'not json {'
  u 2026-10-21T10:30:00.000Z m2 2 20 200 2000
  u 2026-10-21T13:00:00.000Z m9 5000 5000 5000 5000; } > "$TK/projects/$(enc "$WTD/issue-7")/s1.jsonl"   # 끝 뒤(사람이 이어 씀)
u 2026-10-21T10:10:00.000Z m3 3 30 300 3000 > "$TK/projects/$(enc "$WTD/issue-7")/s1/subagents/agent-a.jsonl"
u 2026-10-21T11:00:00.000Z m4 4 40 400 4000 > "$TK/projects/$(enc "$WTD/loop-triage-7-120000")/t.jsonl"
u 2026-10-21T10:20:00.000Z m5 50 500 5000 50000 > "$TK/projects/$(enc /orca/ws/issue-7)/o.jsonl"
u 2026-10-21T10:20:00.000Z x1 9 9 9 9 > "$TK/projects/$(enc "$WTD/issue-70")/a.jsonl"; u 2026-10-21T10:20:00.000Z x2 9 9 9 9 > "$TK/projects/$(enc "$WTD/loop-triage-70-120000")/b.jsonl"
tok() { (cd "$W" && CLAUDE_CONFIG_DIR="$TK" WORKTREE_DIR="$WTD" BRANCH_PREFIX=issue- A="$1" B="$2" X="${3:-}" bash -c 'set -euo pipefail; source rec.sh; ticket_session_dirs 7 $X | session_tokens "$A" "$B"'); }
[[ "$(tok 2026-10-21T09:30:00Z 2026-10-21T12:00:00Z)" == '{"input":10,"output":100,"cache_write":1000,"cache_read":10000}' ]] || fail "토큰 합이 다름(워커·서브에이전트·수습, 중복·시간 밖·다른 티켓 제외): $(tok 2026-10-21T09:30:00Z 2026-10-21T12:00:00Z)"
[[ "$(tok 2026-10-21T09:30:00Z 2026-10-21T12:00:00Z /orca/ws/issue-7 | jq -c '[.input, .output]')" == "[60,600]" ]] || fail "WORKTREE_DIR 밖 작업 폴더(Orca)의 세션 기록을 더하지 않음"
[[ -z "$(tok 2026-10-22T00:00:00Z "")" ]] || fail "응답이 없으면 토큰은 빈 값이어야 함: $(tok 2026-10-22T00:00:00Z "")"
# 기록: 이 티켓의 작업 폴더(CUR_AGENT_PATHS)와 시작 시각부터 지금까지. Codex 와 세션 기록이 없을 때는 tokens 를 남기지 않는다
rec="$(rec_case "" "CLAUDE_CONFIG_DIR='$TK'; WORKTREE_DIR='$WTD'; BRANCH_PREFIX=issue-; CUR_STARTED_ISO=2026-10-21T09:30:00Z; CUR_AGENT_PATHS=\$'$WTD/issue-7\\n/orca/ws/issue-7\\n'")"
[[ "$(jq -c .tokens <<<"$rec")" == '{"input":5060,"output":5600,"cache_write":11000,"cache_read":65000}' ]] || fail "기록의 tokens 가 다름(끝 시각 없이 지금까지): $rec"
[[ "$(rec_case "" "CLAUDE_CONFIG_DIR='$TK'; WORKTREE_DIR='$WTD'; BRANCH_PREFIX=issue-; CUR_STARTED_ISO=2026-10-21T09:30:00Z; AGENT=codex" | jq 'has("tokens")')" == false ]] || fail "Codex 기록에 tokens 가 있음"
[[ "$(rec_case "" | jq 'has("tokens")')" == false ]] || fail "세션 기록이 없는데 tokens 가 있음"
# 리포트: tokens 가 없는 기록만 그 기록의 시작~끝으로 메운다(Codex·이미 있는 값은 그대로, WORKTREE_DIR 이 없으면 아무것도)
recs='[{"issue":7,"agent":"claude","started":"2026-10-21T09:30:00Z","finished":"2026-10-21T12:00:00Z"},{"issue":7,"agent":"codex","started":"2026-10-21T09:30:00Z","finished":"2026-10-21T12:00:00Z"},{"issue":7,"started":"2026-10-21T09:30:00Z","finished":"2026-10-21T12:00:00Z","tokens":{"input":1,"output":1,"cache_write":1,"cache_read":1}}]'
out="$(cd "$W" && CLAUDE_CONFIG_DIR="$TK" WORKTREE_DIR="$WTD" BRANCH_PREFIX=issue- R="$recs" bash -c 'set -euo pipefail; source rec.sh; report_tokens <<<"$R"')"
[[ "$(jq -c '[.[].tokens.output]' <<<"$out")" == "[100,null,1]" ]] || fail "report_tokens 가 다름: $out"
[[ "$(cd "$W" && CLAUDE_CONFIG_DIR="$TK" R="$recs" bash -c 'set -euo pipefail; source rec.sh; report_tokens <<<"$R"' | jq -c '[.[].tokens.output]')" == "[null,null,1]" ]] || fail "WORKTREE_DIR 없이 report_tokens 가 메움"
grep -qF "map(select(.spec == \$spec))' | report_tokens)\"" "$KIT/files/scripts/ticket-loop.sh" && grep -qF 'CUR_AGENT_PATHS+="${wt_path}"' "$KIT/files/scripts/ticket-loop.sh" && grep -qF 'CUR_AGENT_PATHS+="${t_path}"' "$KIT/files/scripts/ticket-loop.sh" \
  || fail "리포트가 report_tokens 를 거치지 않거나, 워커·수습 작업 폴더를 CUR_AGENT_PATHS 에 넣지 않음"
echo "ok  티켓 토큰(세션 기록 합·중복·시간 창·수습 세션·기록·리포트 메우기)"

# effort(#85): 기록에는 루프가 준 값이 아니라 세션 기록의 effort 필드(실제로 돈 값)를 남긴다. 워커는 메인 세션, 리뷰어는 설명에 review·리뷰 와
# 축 이름(Standards·Spec·표준·스펙)이 함께 든 서브에이전트다(설명은 워커가 지어 쓰는 글 — 아래 표기는 실제 기록에서 온 것). 수습 세션·앞선 시도·다른 티켓은 보지 않는다
EF="$W/eff"; ED="$EF/projects/$(enc "$WTD/issue-7")"
e() { printf '{"type":"assistant","timestamp":"%s","effort":"%s","message":{"id":"m","model":"claude-opus-5-6"}}\n' "$1" "$2"; }
agent_log() { mkdir -p "$ED/s1/subagents"; printf '{"agentType":"general-purpose","description":"%s"}' "$2" > "$ED/s1/subagents/agent-$1.meta.json"; e "2026-12-29T10:2$1:00.000Z" "$3" > "$ED/s1/subagents/agent-$1.jsonl"; }
main_log() { rm -rf "$EF"; mkdir -p "$ED"; { e 2026-12-29T09:00:00.000Z max; echo 'not json {'; echo '{"type":"user","timestamp":"2026-12-29T10:00:00.500Z","effort":"max","message":{}}'; local v; for v in "$@"; do e 2026-12-29T10:00:01.000Z "$v"; done; } > "$ED/s1.jsonl"; }
eff_rec() { rec_case "" "CLAUDE_CONFIG_DIR='$EF'; WORKTREE_DIR='$WTD'; BRANCH_PREFIX=issue-; CUR_STARTED_ISO=2026-12-29T09:30:00Z; ${1:-}" | jq -c '[.effort, .review_effort, .subagent_efforts]'; }
given='AGENT_EFFORT=medium; REVIEW_EFFORT=high'
# 리뷰 뒤의 화면 재확인도 이름에 review·리뷰 를 달지만 리뷰어가 아니다 — 세면 지시를 지킨 워커가 어긴 것처럼 보인다
for d in 'Standards review of #7|Spec review of dup:check|Re-check screens after review fixes' 'Standards 축 리뷰|스펙 리뷰 #7|화면 재확인 (#7 리뷰 반영)' '표준 리뷰 #7|Spec 축 리뷰|화면 확인 #7'; do
  main_log medium medium; IFS='|' read -r d1 d2 d3 <<<"$d"; agent_log 1 "$d1" high; agent_log 2 "$d2" high; agent_log 3 "$d3" medium
  [[ "$(eff_rec "$given")" == '["medium","high",null]' ]] || fail "#85: 기록의 effort($d): $(eff_rec "$given")"
done
mkdir -p "$EF/projects/$(enc "$WTD/loop-triage-7-120000")" "$EF/projects/$(enc "$WTD/issue-70")"
e 2026-12-29T10:50:00.000Z low | tee "$EF/projects/$(enc "$WTD/loop-triage-7-120000")/t.jsonl" > "$EF/projects/$(enc "$WTD/issue-70")/a.jsonl"
[[ "$(eff_rec "$given")" == '["medium","high",null]' ]] || fail "#85: 수습 세션이나 다른 티켓의 effort 를 셈: $(eff_rec "$given")"
# 루프가 준 값과 달라도 실제로 돈 값이다 — 워커가 리뷰 문장을 따르지 않은 것, 세션 도중 바뀐 것(나온 순서), 두 리뷰어가 다른 것
main_log xhigh; agent_log 1 'Standards review' xhigh; agent_log 2 'Spec review' high
[[ "$(eff_rec "$given")" == '["xhigh","xhigh, high",null]' ]] || fail "#85: 따르지 않은 effort 가 기록에 드러나지 않음: $(eff_rec "$given")"
main_log medium high medium; [[ "$(eff_rec)" == '["medium, high",null,null]' ]] || fail "#85: 도중에 바뀐 effort 를 순서대로 적지 않음: $(eff_rec)"
# 리뷰어로 볼 서브에이전트가 없으면 서브에이전트 전체를 레벨별로 센다
main_log medium; agent_log 1 'Check standards' high; agent_log 2 'Check spec' high; agent_log 3 '화면 확인 #7' medium
[[ "$(eff_rec "$given")" == '["medium",null,{"high":2,"medium":1}]' ]] || fail "#85: 리뷰어를 가르지 못한 기록: $(eff_rec "$given")"
# 워커의 effort 는 읽혔는데 서브에이전트가 없으면 리뷰는 돌지 않은 것이다(리뷰 전에 멈춤 등) — 준 값으로 메우지 않는다
main_log medium; [[ "$(eff_rec "$given")" == '["medium",null,null]' ]] || fail "#85: 돌지 않은 리뷰의 effort 를 준 값으로 메움: $(eff_rec "$given")"
# 세션 기록에 effort 가 없으면 루프가 준 값 — 돈 값과 구별되게 (requested)를 붙인다. 준 값도 없으면 칸이 없다. Codex 는 세션 기록을 읽지 않는다
rm -rf "$EF"; mkdir -p "$ED"; u 2026-12-29T10:00:01.000Z m1 1 1 1 1 > "$ED/s1.jsonl"
[[ "$(eff_rec "$given")" == '["medium (requested)","high (requested)",null]' && "$(eff_rec)" == '[null,null,null]' ]] || fail "#85: effort 가 없는 세션의 기록: $(eff_rec "$given") $(eff_rec)"
main_log xhigh; [[ "$(eff_rec 'AGENT=codex; AGENT_EFFORT=medium')" == '["medium (requested)",null,null]' ]] || fail "#85: Codex 기록의 effort: $(eff_rec 'AGENT=codex; AGENT_EFFORT=medium')"
echo "ok  티켓 기록의 effort — 세션 기록에서 읽은 워커·리뷰어의 값, 없으면 준 값(#85)"

# 템플릿 자리표: 무거운 테스트는 스위트와 파일 하나 실행 명령 두 자리표로, 설정 스킬의 결정 표가 둘 다 묻는다
for f in .ticket-loop/worker-rules.md .agents/skills/implement/SKILL.md .agents/skills/pr/SKILL.md; do
  grep -q '__HEAVY_TEST_FILE__' "$KIT/templates/$f" || fail "templates/$f 에 __HEAVY_TEST_FILE__ 없음"
done
[[ ! -e "$KIT/templates/.claude" && ! -e "$KIT/files/.claude" ]] || fail "키트에 옛 배치(templates/.claude, files/.claude)가 남음"
grep -rq '__HEAVY_TESTS_RULE__' "$KIT/templates" "$KIT/files" && fail "옛 자리표 __HEAVY_TESTS_RULE__ 가 남음"
grep -q '`__HEAVY_TESTS__`' "$KIT/files/.agents/skills/setup-ticket-loop/SKILL.md" && grep -q '`__HEAVY_TEST_FILE__`' "$KIT/files/.agents/skills/setup-ticket-loop/SKILL.md" || fail "setup-ticket-loop 결정 표에 무거운 테스트 자리표가 없음"
echo "ok  무거운 테스트 자리표"

# 검증 규칙(#79): 전체 묶음은 첫 커밋 앞 1회, 리뷰 반영 커밋 앞은 빠른 검사 __CHECK__ + 바뀐 테스트 파일(전체는 PR CI). 탈출구(큰 반영)와
# 반영 커밋이 없을 때를 둘 다 말한다. CI가 __VERIFY__를 다 덮지 않는 저장소는 setup 스킬이 그 문단·줄을 "두 번" 문장으로 바꾼다
IMPL="$KIT/templates/.agents/skills/implement/SKILL.md"; WR="$KIT/templates/.ticket-loop/worker-rules.md"; SETUP="$KIT/files/.agents/skills/setup-ticket-loop/SKILL.md"
! grep -q 'exactly twice' "$IMPL" && grep -q '__CHECK__' "$IMPL" && grep -q 'Before the review-fix commit' "$IMPL" && grep -q 'shared code' "$IMPL" && grep -q 'no review-fix commit' "$IMPL" \
  || fail "implement 템플릿이 #79 검증 규칙(첫 커밋 앞 1회, 리뷰 반영 앞 __CHECK__·탈출구·반영 커밋 없음)을 말하지 않음"
! grep -q '리뷰 반영 커밋 직전 1회\|ticket-review 반영 커밋 직전 1회' "$WR" && grep -q '__CHECK__' "$WR" && grep -q '공유 코드' "$WR" && grep -q '반영 커밋이 없으면' "$WR" \
  || fail "worker-rules 템플릿이 #79 검증 규칙을 말하지 않음"
grep -q '^| `__CHECK__` |' "$SETUP" && grep -q '`__TYPECHECK__`와 같은 값' "$SETUP" || fail "setup-ticket-loop 결정 표에 __CHECK__(없으면 __TYPECHECK__와 같은 값)가 없음"
grep -q 'CI가 `__VERIFY__`를 다 덮' "$SETUP" && grep -q 'Run `__VERIFY__` again right before the review-fix commit' "$SETUP" && grep -q '반영 커밋 직전에도 `__VERIFY__`를 1회 돌린다' "$SETUP" \
  || fail "setup-ticket-loop 이 CI가 __VERIFY__를 다 덮지 않을 때 쓸 '두 번' 문장을 주지 않음"
grep -q 'before the review fixes' "$KIT/templates/.agents/skills/pr/SKILL.md" && grep -q 'Review-fix commit' "$KIT/templates/.agents/skills/pr/SKILL.md" \
  || fail "pr 템플릿 Verification 이 전체 묶음 결과(리뷰 반영 전 커밋)와 리뷰 반영 앞 검사를 가르지 않음"
echo "ok  검증 규칙(#79 — 전체 묶음은 첫 커밋 앞 1회, 리뷰 반영 앞은 __CHECK__·바뀐 테스트 파일)"

# 스펙 리포트 jq 프로그램을 고정 자료로 그려 본다(GitHub 없이). 병합·중단·기록 없음 세 경우가 표에 나와야 한다.
# 고정 문구는 영어, GitHub에서 온 제목과 기록의 중단 사유는 원문(한국어) 그대로여야 한다
REPORT_JQ="$(sed -n "/^read -r -d '' REPORT_JQ <<'JQ'/,/^JQ\$/p" "$KIT/files/scripts/ticket-loop.sh" | sed '1d;$d')"
[[ -n "$REPORT_JQ" ]] || fail "REPORT_JQ 블록을 찾지 못함"
jq -rn --arg prefix issue- --arg now "2026-10-12 09:00" --arg heading "사람 확인 필요" \
  --argjson spec '{"number":40,"title":"스펙","state":"OPEN","url":"https://x/40"}' \
  --argjson issues '[{"number":41,"title":"T01: 하나","state":"closed","url":"https://x/41","assignees":0},
                     {"number":42,"title":"T02: 둘","state":"open","url":"https://x/42","assignees":1},
                     {"number":43,"title":"T03: 셋","state":"closed","url":"https://x/43","assignees":0},
                     {"number":44,"title":"T04: 넷","state":"closed","url":"https://x/44","assignees":0},
                     {"number":4,"title":"T05: 다섯","state":"open","url":"https://x/4","assignees":0},
                     {"number":45,"title":"T06: 여섯","state":"closed","url":"https://x/45","assignees":0},
                     {"number":46,"title":"T07: 일곱","state":"closed","url":"https://x/46","assignees":0},
                     {"number":47,"title":"T08: 여덟","state":"closed","url":"https://x/47","assignees":0},
                     {"number":48,"title":"T09: 아홉","state":"closed","url":"https://x/48","assignees":0}]' \
  --argjson prs '[{"number":50,"title":"T01 PR","body":"- [x] a\n- [ ] b\n\n## 사람 확인 필요\n\n- 산식을 기획과 <다르게> 구현했다\n### 근거\n- 용어집도 고쳤다\n\n## Remaining judgement calls\n- 기록용","state":"MERGED","url":"https://x/p50","createdAt":"2026-10-12T00:20:00Z","mergedAt":"2026-10-12T00:30:00Z","headRefName":"issue-41-one"},
                  {"number":51,"title":"T03 PR","body":"## 사람 확인 필요 ##\n\n\n## Remaining judgement calls\n- x","state":"MERGED","url":"https://x/p51","createdAt":"2026-10-11T00:40:00Z","mergedAt":"2026-10-11T01:00:00Z","headRefName":"issue-43-three"},
                  {"number":52,"title":"T04 PR","body":"## Remaining judgement calls\n- 사람 확인 필요 라는 글자만 있고 제목은 아님","state":"MERGED","url":"https://x/p52","createdAt":"2026-10-11T02:00:00Z","mergedAt":"2026-10-11T03:00:00Z","headRefName":"issue-44"},
                  {"number":53,"title":"T06 PR","body":"","state":"MERGED","url":"https://x/p53","createdAt":"2026-10-12T01:50:00Z","mergedAt":"2026-10-12T03:30:00Z","headRefName":"issue-45-six"},
                  {"number":54,"title":"T07 PR","body":"","state":"MERGED","url":"https://x/p54","createdAt":"2026-10-12T04:00:00Z","mergedAt":"2026-10-12T04:10:00Z","headRefName":"issue-46-seven"},
                  {"number":55,"title":"T08 PR","body":"","state":"MERGED","url":"https://x/p55","createdAt":"2026-10-13T00:40:00Z","mergedAt":"2026-10-13T00:50:00Z","headRefName":"issue-47-eight"},
                  {"number":56,"title":"T09 PR","body":"","state":"MERGED","url":"https://x/p56","createdAt":"2026-10-13T02:10:00Z","mergedAt":"2026-10-13T02:11:00Z","headRefName":"issue-48-nine"}]' \
  --argjson recs '[{"spec":40,"issue":41,"title":"T01: 하나","result":"merged","started":"2026-10-12T00:00:00Z","finished":"2026-10-12T00:31:00Z","wall_sec":1860,"repairs":1,"idle_false_positives":0,"agent":"claude","pr":50,"ci_sec":200,"post_merge":"통과 90초","model":"Opus 5.5"},
                   {"spec":40,"issue":42,"title":"T02: 둘","result":"stopped","reason":"워커가 PR 없이 멈췄습니다","started":"2026-10-12T01:00:00Z","finished":"2026-10-12T01:10:00Z","wall_sec":600,"repairs":0,"idle_false_positives":2,"agent":"claude"},
                   {"spec":40,"issue":43,"title":"T03: 셋","result":"merged","started":"2026-10-11T00:00:00Z","finished":"2026-10-11T01:01:00Z","wall_sec":3660,"repairs":0,"idle_false_positives":0,"agent":"claude","pr":51,"ci_sec":100,"post_merge":"failed in 12s","model":"Opus 5.5"},
                   {"spec":40,"issue":44,"title":"T04: 넷","result":"merged","effort":"xhigh","started":"2026-10-11T02:00:00Z","finished":"2026-10-11T03:01:00Z","wall_sec":3660,"repairs":0,"idle_false_positives":0,"agent":"claude","pr":52,"ci_sec":100,"post_merge":"passed on retry in 300s (first run failed in 2640s)","model":"Opus 5.5","triage":"resumed (project, fix PR #131 merged): 기대값 <열> 맞춤"},
                   {"spec":40,"issue":45,"title":"T06: 여섯","result":"stopped","reason":"수리 뒤 새 커밋 없음","started":"2026-10-12T01:00:00Z","finished":"2026-10-12T02:00:00Z","wall_sec":3600,"repairs":1,"idle_false_positives":0,"agent":"claude","pr":53,"post_merge":"skipped","model":"Opus 5.5"},
                   {"spec":40,"issue":46,"title":"T07: 일곱","result":"stopped","reason":"정리 중 예기치 않은 종료","started":"2026-10-12T03:50:00Z","finished":"2026-10-12T04:20:00Z","wall_sec":1800,"repairs":0,"idle_false_positives":0,"agent":"claude","pr":54,"ci_sec":60,"post_merge":"passed in 30s","model":"Opus 5.5"},
                   {"spec":40,"issue":47,"title":"T08: 여덟","result":"merged","effort":"medium","review_effort":"high (requested)","started":"2026-10-13T00:00:00Z","finished":"2026-10-13T01:30:00Z","wall_sec":5400,"impl_sec":1800,"repair_sec":300,"ci_wait_sec":420,"post_merge_sec":2700,"repairs":1,"idle_false_positives":0,"usage_limit_wait_sec":3600,"agent":"claude","pr":55,"ci_sec":400,"post_merge":"passed in 2700s","model":"Opus 5.5","tokens":{"input":2000,"output":222000,"cache_write":826000,"cache_read":83300000}},
                   {"spec":40,"issue":48,"title":"T09: 아홉","result":"merged","effort":"medium, <b>","subagent_efforts":{"high":2,"medium":1},"started":"2026-10-13T02:00:00Z","finished":"2026-10-13T02:11:40Z","wall_sec":700,"impl_sec":600,"repair_sec":0,"ci_wait_sec":0,"post_merge_sec":0,"repairs":0,"idle_false_positives":0,"agent":"claude","pr":56,"ci_sec":-1,"post_merge":"skipped","model":"Opus 5.5","tokens":{"input":500,"output":900,"cache_write":0,"cache_read":0}}]' \
  "$REPORT_JQ" > "$T/report.html" || fail "스펙 리포트 jq 실패"
for want in '<!doctype html>' '<html lang="en">' 'PR #50' 'Acceptance criteria 1/2' '>Merged<' '>Stopped<' 'Stop reason: 워커가 PR 없이 멈췄습니다' 'Opus 5.5' 'PR created→merged' 'not recorded' '1 repair · post-merge check passed</div>' '0 repairs · post-merge check failed</div>' 'post-merge check passed on retry (first run failed) · triage' 'triage resumed (project, fix PR #131 merged): 기대값 &lt;열&gt; 맞춤' 'T01: 하나' 'waited 1h 0m for the usage limit' 'port waits, usage-limit waits and triage'; do
  grep -qF "$want" "$T/report.html" || fail "스펙 리포트에 '$want' 없음"
done
# head 가 정확히 issue-44 인 PR #52 는 T04 의 PR 이고(Merged 3건), 이슈 4 에는 붙지 않는다(기록도 PR 도 없는 이슈 4 는 Not started)
[[ "$(grep -o 'PR #52' "$T/report.html" | wc -l | tr -d ' ')" == "1" ]] || fail "스펙 리포트: head 가 issue-44 인 PR #52 가 한 번 나와야 함"
[[ "$(grep -o 'badge ok">Merged<' "$T/report.html" | wc -l | tr -d ' ')" == "6" ]] || fail "스펙 리포트: Merged 배지가 6건(41·43·44·46·47·48)이어야 함"
grep -qF '<div class="v">7</div><div class="l">Merged</div>' "$T/report.html" || fail "스펙 리포트: KPI Merged 가 7(멈춘 뒤 병합 포함)여야 함"
# 멈춘 뒤 루프 밖에서 병합된 티켓(#45): 배지·멈춘 사유·멈춘 뒤 병합까지 걸린 시간, 경과는 멈출 때까지라고 밝히고, 마친 시각은 병합 시각.
# 0.9.6까지 멈춘 기록에 남던 post_merge "skipped"는 그리지 않는다. 루프가 병합하고 나서 멈춘 티켓(#46)은 Merged 에 멈춘 사유를 단다
row45="$(grep -F 'https://x/45"' "$T/report.html")"; row46="$(grep -F 'https://x/46"' "$T/report.html")"
for want in 'badge warn">Merged after stop<' 'Stop reason: 수리 뒤 새 커밋 없음' '1 repair · merged outside the loop 1h 30m after the stop' '1h 0m<div class="muted small">loop, until the stop</div>'; do
  grep -qF "$want" <<<"$row45" || fail "스펙 리포트: 멈춘 뒤 병합된 행에 '$want' 없음: $row45"
done
! grep -q 'post-merge check skipped' <<<"$row45" || fail "스펙 리포트: 병합 전에 멈춘 기록의 post_merge skipped 를 그림: $row45"
grep -qF "$(jq -rn '"2026-10-12T03:30:00Z" | fromdate | strflocaltime("%Y-%m-%d<br>%H:%M")')" <<<"$row45" || fail "스펙 리포트: 멈춘 뒤 병합된 행의 마친 시각이 병합 시각이 아님: $row45"
grep -qF 'badge ok">Merged<' <<<"$row46" && grep -qF 'Stop reason: 정리 중 예기치 않은 종료' <<<"$row46" && grep -qF 'post-merge check passed</div>' <<<"$row46" && ! grep -q 'after the stop' <<<"$row46" \
  || fail "스펙 리포트: 루프가 병합한 뒤 멈춘 행이 다름: $row46"
[[ "$(grep -o 'badge muted">Not started<' "$T/report.html" | wc -l | tr -d ' ')" == "1" ]] || fail "스펙 리포트: 이슈 4 가 Not started 여야 함(issue-44 PR 이 #4 에 붙음?)"
# 사람 확인 필요 절(REPORT_DECISIONS_HEADING, #25): 제목이 글자 그대로 같은 절이 있고 본문이 비지 않은 PR(#50)만 머리 목록에 — 하위 절(###)은 본문에
# 포함, 다음 같은 수준 제목 앞까지, 글자는 이스케이프. 빈 절(#51)·제목 아닌 글자(#52)는 없다. KPI 타일에 건수, 그 행에만 표시(flag), data-count 로 건수
grep -qF '<section class="dec" id="decisions" data-count="1"><h2>사람 확인 필요 <span class="muted">— 1 PR</span></h2>' "$T/report.html" || fail "스펙 리포트: 사람 확인 필요 목록 머리가 다름: $(grep -o '<section class="dec"[^>]*><h2>[^<]*<[^<]*' "$T/report.html")"
grep -qF '<div class="item"><div class="who"><a href="https://x/41">#41</a> T01: 하나 · <a href="https://x/p50">PR #50</a></div><div class="md">- 산식을 기획과 &lt;다르게&gt; 구현했다
### 근거
- 용어집도 고쳤다</div></div></section>' "$T/report.html" || fail "스펙 리포트: 사람 확인 필요 항목이 다름: $(grep -o '<div class="item">.*</section>' "$T/report.html")"
grep -qF '<div class="kpi"><div class="v">1</div><div class="l">사람 확인 필요</div></div>' "$T/report.html" || fail "스펙 리포트: 사람 확인 필요 KPI 가 1 이 아님"
[[ "$(grep -o 'class="flag"' "$T/report.html" | wc -l | tr -d ' ')" == "1" ]] && grep -F 'https://x/41"' "$T/report.html" | grep -qF '<div class="flag"><a href="#decisions">⚑ 사람 확인 필요</a></div>' \
  || fail "스펙 리포트: 사람 확인 필요 표시가 #41 행에만 있어야 함"
! grep -F 'https://x/43"' "$T/report.html" | grep -q 'class="flag"' || fail "스펙 리포트: 빈 절인 #43 행에 표시가 붙음"
# 구현·CI·병합 뒤 검증 열과 경과 막대. 0.9.8 기록(#47·#48)은 단계별 시간 그대로(구현에 수리 포함), 지난 기록은 어림한다: 구현은 PR 생성
# 시각 − 시작(수리가 있었으면 "excl. repairs", PR 생성이 시작과 같으면 —), PR 없이 멈춘 기록은 경과 전부, CI 는 ci_sec(수리가 있었으면
# "last run only"), 병합 뒤 검증은 결과 문자열의 초를 더한 값. 결과 브리프에는 걸린 시간을 다시 적지 않는다
cells() { grep -F "https://x/$1\"" "$T/report.html"; }
for pair in \
  '47|<td class="nw">35m<div class="muted small">incl. repair 5m</div></td><td class="nw">7m</td><td class="nw">45m</td><td class="nw">1h 30m<div class="bar" title="implementation 35m · CI 7m · post-merge check 45m · other 3m"><i class="s-impl" style="width:38.8%"></i><i class="s-ci" style="width:7.7%"></i><i class="s-post" style="width:50%"></i></div><div class="muted small">other 3m</div></td>' \
  '48|<td class="nw">10m</td><td class="nw">none<div class="muted small">path excluded</div></td><td class="nw">—</td><td class="nw">11m<div class="bar"' \
  '41|<td class="nw">20m<div class="muted small">excl. repairs</div></td><td class="nw">3m<div class="muted small">last run only</div></td><td class="nw">1m</td>' \
  '42|<td class="nw">10m</td><td class="nw">—</td><td class="nw">—</td>' \
  '43|<td class="nw">40m</td><td class="nw">1m</td><td class="nw">12s</td><td class="nw">1h 1m<div class="bar"' \
  '44|<td class="nw">—</td><td class="nw">1m</td><td class="nw">49m</td>' \
  '45|<td class="nw">50m<div class="muted small">excl. repairs</div></td><td class="nw">—</td><td class="nw">—</td><td class="nw">1h 0m<div class="muted small">loop, until the stop</div><div class="bar" title="implementation 50m · other 10m">' \
  '4|<td class="nw">—</td><td class="nw">—</td><td class="nw">—</td><td class="nw">—</td>'; do
  grep -qF "${pair#*|}" <<<"$(cells "${pair%%|*}")" || fail "스펙 리포트: #${pair%%|*} 행의 단계 열이 다름: $(cells "${pair%%|*}")"
done
grep -qF 'post-merge check skipped' <<<"$(cells 48)" && ! grep -q 'class="bar"' <<<"$(cells 4)" || fail "스펙 리포트: CI 없는 PR 의 검증 건너뜀이 없거나 기록 없는 행에 막대가 있음"
! grep -o '<div class="bits">[^<]*</div>' "$T/report.html" | grep -qE ' in [0-9]+s|CI [0-9]' || fail "스펙 리포트: 결과 브리프에 걸린 시간이 남음(열로 옮겼다)"
# 토큰 열: 합(네 값)과 out·new in(캐시 밖 입력 + 캐시 쓰기)·cached, 정확한 값은 title. 기록에 없으면 —
grep -qF '<td class="nw"><span title="input 2000 · cache write 826000 · cache read 83300000 · output 222000">84.3M</span><div class="muted small">out 222k<br>new in 828k<br>cached 83.3M</div></td><td class="nw">Opus 5.5<' <<<"$(cells 47)" \
  && grep -qF '>1k</span><div class="muted small">out 900<br>new in 500<br>cached 0</div>' <<<"$(cells 48)" \
  && grep -qF '<td class="nw">—</td><td class="nw">Opus 5.5<' <<<"$(cells 41)" || fail "스펙 리포트: 토큰 열이 다름: $(cells 47)"
for want in '<div class="v">84.3M</div><div class="l">Tokens (output 222k)</div>' '<div class="v">2h 55m</div><div class="l"><span class="dot s-impl"></span>Implementation</div>' '<div class="v">14m</div><div class="l"><span class="dot s-ci"></span>CI</div>' '<div class="v">1h 36m</div><div class="l"><span class="dot s-post"></span>Post-merge check</div>'; do
  grep -qF "$want" "$T/report.html" || fail "스펙 리포트: 단계 합계 KPI '$want' 없음"
done
# 모델 옆의 effort(#85): 워커와 리뷰어, 리뷰어를 못 가른 기록은 서브에이전트의 레벨별 개수, 없으면 not recorded. 루프 기록이 없는 행에는 줄이 없다
for pair in '47|Opus 5.5<div class="muted small">effort medium<br>review high (requested)</div></td>' \
  '48|Opus 5.5<div class="muted small">effort medium, &lt;b&gt;<br>subagents high ×2, medium ×1</div></td>' \
  '44|Opus 5.5<div class="muted small">effort xhigh<br>review not recorded</div></td>' \
  '41|Opus 5.5<div class="muted small">effort not recorded</div></td>' '4|<td class="nw">not recorded</td>'; do
  grep -qF "${pair#*|}" <<<"$(cells "${pair%%|*}")" || fail "#85: 스펙 리포트 #${pair%%|*} 행의 effort 가 다름: $(cells "${pair%%|*}")"
done
echo "ok  스펙 리포트 렌더(head 가 issue-N 그대로인 PR, 멈춘 뒤 병합된 티켓, 구현·CI·병합 뒤 검증 열 포함)"

# 없음 표시(REPORT_DECISIONS_NONE, #39): 절 본문에서 목록 기호(-·*)와 마침표를 걷은 것이 없음 표시와 같으면(대소문자 무시) 빈 절처럼
# 목록·건수·표시에서 빠진다. 뒤에 내용이 붙은 #45 는 남는다. 목록은 --arg none 에서 읽는다 — 다른 목록이면 걸러지는 PR 도 다르다
none_report() {  # $1 --arg none → 리포트 HTML
  jq -rn --arg prefix issue- --arg now "2026-10-12 09:00" --arg heading "사람 확인 필요" --arg none "$1" \
    --argjson spec '{"number":40,"title":"스펙","state":"OPEN","url":"https://x/40"}' \
    --argjson issues "$(jq -nc '[range(41; 46) | {number: ., title: "T\(.)", state: "closed", url: "https://x/\(.)", assignees: 0}]')" \
    --argjson prs "$(jq -nc --argjson bodies '["없음", "- 없음", "없음.", "* n/a.", "- 없음 — 다만 산식은 기획 확인"]' '[range(5) | {number: (50 + .), title: "P",
      body: "## 사람 확인 필요\n\n\($bodies[.])\n\n## 검증\n- ok", state: "MERGED", url: "https://x/p\(50 + .)", createdAt: "2026-10-12T00:20:00Z",
      mergedAt: "2026-10-12T00:30:00Z", headRefName: "issue-\(41 + .)"}]')" --argjson recs '[]' "$REPORT_JQ"
}
none_report "없음|none|N/A" > "$T/report-none.html" || fail "스펙 리포트(없음 표시) jq 실패"
grep -qF '<section class="dec" id="decisions" data-count="1">' "$T/report-none.html" \
  && grep -qF '<div class="item"><div class="who"><a href="https://x/45">#45</a> T45 · <a href="https://x/p54">PR #54</a></div><div class="md">- 없음 — 다만 산식은 기획 확인</div></div></section>' "$T/report-none.html" \
  && grep -qF '<div class="kpi"><div class="v">1</div><div class="l">사람 확인 필요</div></div>' "$T/report-none.html" \
  && [[ "$(grep -o 'class="flag"' "$T/report-none.html" | wc -l | tr -d ' ')" == "1" ]] \
  || fail "스펙 리포트: 없음 표시뿐인 절(없음·- 없음·없음.·* n/a.)이 목록에 남음: $(grep -o '<section class="dec"[^>]*>.*</section>' "$T/report-none.html")"
none_report "해당 없음|N/A" | grep -qF 'id="decisions" data-count="4"' || fail "스펙 리포트: REPORT_DECISIONS_NONE 목록을 따르지 않음(없음 셋과 #45 가 남아야 함)"
echo "ok  스펙 리포트 — 없음 표시뿐인 '사람 확인 필요' 절은 건수에서 빠진다(#39)"

# write_spec_report(#25): 가짜 gh 로 리포트를 쓰고, REPORT_DECISIONS_HEADING 이 있으면 블록의 data-count 를 REPORT_DECISIONS 로 읽어 로그 줄에
# "'<제목>': N PR(s)" 를 붙인다. 제목이 없으면 0 이고 로그 줄은 전과 같다
WS="$T/wsr"; mkdir -p "$WS/bin"
{ sed -n "/^read -r -d '' REPORT_JQ <<'JQ'/,/^JQ\$/p" "$KIT/files/scripts/ticket-loop.sh"
  sed -n '/^REPORT_DECISIONS_NONE=/p; /^open_report() {/,/^}/p; /^report_tokens() {/,/^}/p; /^REPORT_DECISIONS=""/p; /^write_spec_report() {/,/^}/p' "$KIT/files/scripts/ticket-loop.sh"; } > "$WS/fn.sh"
grep -q '^write_spec_report() {' "$WS/fn.sh" && grep -q '^REPORT_DECISIONS=""' "$WS/fn.sh" && grep -q '^REPORT_DECISIONS_NONE=' "$WS/fn.sh" \
  || fail "write_spec_report·REPORT_DECISIONS·REPORT_DECISIONS_NONE 를 찾지 못함"
cat > "$WS/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
  "issue view") echo '{"number":40,"title":"스펙","state":"OPEN","url":"https://x/40"}' ;;
  "api repos/o/r/issues/40/sub_issues?per_page=100") echo '{"number":41,"title":"T01","state":"closed","url":"https://x/41","assignees":0}' ;;
  "pr list") if [[ -n "${GH_PRS:-}" ]]; then cat "$GH_PRS"; else echo "$PR50"; fi ;;
  *) echo "unexpected gh $*" >&2; exit 9 ;;
esac
GH
chmod +x "$WS/bin/gh"
PR50='[{"number":50,"title":"P","body":"## 사람 확인 필요\n- 정했다","state":"MERGED","url":"https://x/p50","createdAt":"2026-10-12T00:20:00Z","mergedAt":"2026-10-12T00:30:00Z","headRefName":"issue-41-one"}]'
wsr_case() {  # $1 REPORT_DECISIONS_HEADING, $2 gh pr list 가 낼 파일(없으면 PR50) → "로그 줄|REPORT_DECISIONS|리포트의 data-count 유무"
  (cd "$WS" && PATH="$WS/bin:$PATH" PR50="$PR50" GH_PRS="${2:-}" PARENT=40 REPORT_DIR="$WS/reports" RECORDS_FILE="$WS/none.jsonl" ROOT="$WS" OWNER_REPO=o/r BRANCH_PREFIX=issue- REPORT_OPEN=0 WORKTREE_DIR="" REPORT_DECISIONS_HEADING="$1" \
    bash -c 'set -euo pipefail; log() { shift; echo "$*"; }; source fn.sh; write_spec_report; echo "|$REPORT_DECISIONS|$(grep -c "id=\"decisions\" data-count=\"1\"" reports/spec-40.html || true)"' | tr -d '\n')
}
[[ "$(wsr_case "사람 확인 필요")" == "spec #40 report: reports/spec-40.html — '사람 확인 필요': 1 PR — review it, then commit it via a PR|1|1" ]] || fail "write_spec_report(제목 있음): $(wsr_case "사람 확인 필요")"
[[ "$(wsr_case "")" == "spec #40 report: reports/spec-40.html — review it, then commit it via a PR|0|0" ]] || fail "write_spec_report(제목 없음): $(wsr_case "")"
echo "ok  write_spec_report — REPORT_DECISIONS_HEADING 의 건수를 로그 줄과 REPORT_DECISIONS 에"
# #37: PR 목록 JSON 이 명령 인자 한도(macOS 는 인자·환경 합 1MB, Linux 는 인자 하나 128KB)를 넘어도 리포트를 쓴다.
# 본문이 긴 PR 300건(약 1.3MB, 한국어라 UTF-8 3바이트) 뒤에 #41 의 PR50 — 결과는 PR50 하나일 때와 같아야 한다
jq -c --argjson pr50 "$PR50" -n '[range(300) | {number: (100 + .), title: "P\(.)", body: ("가" * 1500), state: "MERGED", url: "https://x/p\(100 + .)",
  createdAt: "2026-10-12T00:20:00Z", mergedAt: "2026-10-12T00:30:00Z", headRefName: "issue-9\(.)-x"}] + $pr50' > "$WS/big-prs.json"
[[ "$(wc -c < "$WS/big-prs.json")" -gt 1100000 ]] || fail "write_spec_report(큰 PR 목록): 고정 자료가 1MB 를 넘지 않음"
[[ "$(wsr_case "사람 확인 필요" "$WS/big-prs.json")" == "spec #40 report: reports/spec-40.html — '사람 확인 필요': 1 PR — review it, then commit it via a PR|1|1" ]] \
  || fail "write_spec_report(큰 PR 목록): $(wsr_case "사람 확인 필요" "$WS/big-prs.json" 2>&1)"
# 생성이 jq 에서 실패하면(여기서는 잘린 PR 목록) 이전 리포트는 그대로 남고 임시 파일도 남지 않는다 — 전에는 jq 보다 먼저 연 > 가 비웠다
printf '[{"number":50,"title":"P"' > "$WS/cut-prs.json"; printf 'previous report\n' > "$WS/reports/spec-40.html"
[[ "$(wsr_case "" "$WS/cut-prs.json" 2>/dev/null)" == "spec #40: report generation failed — rerun ticket-loop.sh --parent 40 to regenerate it||0" ]] \
  || fail "write_spec_report(실패): $(wsr_case "" "$WS/cut-prs.json" 2>&1)"
[[ "$(cat "$WS/reports/spec-40.html")" == "previous report" && "$(ls "$WS/reports")" == "spec-40.html" ]] \
  || fail "write_spec_report(실패): 이전 리포트를 지우거나 임시 파일을 남김: $(ls -l "$WS/reports"; head -c 200 "$WS/reports/spec-40.html")"
echo "ok  write_spec_report — 1MB 가 넘는 PR 목록, 실패하면 이전 리포트를 남김(#37)"
# #39: 절 본문이 없음 표시뿐인 PR 은 로그 줄의 건수에도 없다 — REPORT_DECISIONS_NONE 의 기본값이 jq 까지 간다
jq -c '.[0].body = "## 사람 확인 필요\n- 없음."' <<<"$PR50" > "$WS/none-prs.json"
[[ "$(wsr_case "사람 확인 필요" "$WS/none-prs.json")" == "spec #40 report: reports/spec-40.html — '사람 확인 필요': 0 PRs — review it, then commit it via a PR|0|0" ]] \
  || fail "write_spec_report(없음 표시): $(wsr_case "사람 확인 필요" "$WS/none-prs.json" 2>&1)"
echo "ok  write_spec_report — 없음 표시뿐인 절은 건수에 없다(#39)"

# npx 껍질: 새 저장소에 --yes 로 설치하면 install.sh 결과에 더해 loop.env(BACKEND 줄)와 kit.json(커밋·ref)이 생긴다.
# 두 번째 실행은 loop.env 를 건드리지 않고, cmux 는 아직 거절한다
N="$T/npx"; mkdir -p "$N"; git -C "$N" init -q -b main; git -C "$N" commit -q --allow-empty -m init
out="$(cd "$N" && node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential --no-orca)" || fail "npx 껍질 init 실패"
[[ -x "$N/scripts/ticket-loop.sh" && -f "$N/.claude/skills/setup-ticket-loop/SKILL.md" ]] || fail "npx 껍질이 install.sh 를 부르지 않음"
# 첫 줄은 루프와 같은 머리줄(kit_banner 와 글자까지 같다)
want="$(logc "kit_banner \"ticket-loop-kit $(cat "$KIT/VERSION") ($(git -C "$KIT" rev-parse HEAD | cut -c1-7))\"" | awk 'NF')"
[[ "$(awk 'NF { print; exit }' <<<"$out")" == "$want" ]] || fail "npx 껍질의 첫 줄이 루프 머리줄과 다르다: $(awk 'NF { print; exit }' <<<"$out")"
grep -qxF 'BACKEND="${BACKEND:-orca}"' "$N/.ticket-loop/loop.env" || fail "loop.env 에 BACKEND 줄 없음"
grep -qxF 'AGENT="${AGENT:-claude}"' "$N/.ticket-loop/loop.env" || fail "loop.env 에 AGENT 줄 없음"
[[ "$(jq -r .commit "$N/.ticket-loop/kit.json")" == "$(git -C "$KIT" rev-parse HEAD)" ]] || fail "kit.json commit 이 키트 HEAD 와 다르다"
[[ "$(jq -r .ref "$N/.ticket-loop/kit.json")" == "local" ]] || fail "kit.json ref 가 local 이 아니다"
printf 'CI_SKIP_REGEX="${CI_SKIP_REGEX:-^docs/}"\n' >> "$N/.ticket-loop/loop.env"; cp "$N/.ticket-loop/loop.env" "$N/before.env"
(cd "$N" && node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential --no-orca >/dev/null) || fail "npx 껍질 재실행 실패"
cmp -s "$N/before.env" "$N/.ticket-loop/loop.env" || fail "재실행이 loop.env 를 바꿈"
sed -i.bak '/^BACKEND=/d' "$N/.ticket-loop/loop.env"
(cd "$N" && node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential --no-orca >/dev/null) || fail "npx 껍질 세 번째 실행 실패"
grep -qxF 'BACKEND="${BACKEND:-orca}"' "$N/.ticket-loop/loop.env" || fail "BACKEND 줄이 없는 loop.env 에 줄을 덧붙이지 않음"
grep -q 'CI_SKIP_REGEX' "$N/.ticket-loop/loop.env" && grep -qxF 'AGENT="${AGENT:-claude}"' "$N/.ticket-loop/loop.env" || fail "BACKEND 줄을 덧붙이며 기존 줄을 잃음"
X="$T/npx-codex"; mkdir -p "$X"; git -C "$X" init -q -b main; git -C "$X" commit -q --allow-empty -m init
out="$(cd "$X" && node "$KIT/bin/ticket-loop-kit.js" init --yes --agent codex --no-skills --no-github --no-git-credential --no-orca 2>&1)" || fail "--agent codex init 실패: $out"
grep -qxF 'AGENT="${AGENT:-codex}"' "$X/.ticket-loop/loop.env" || fail "--agent codex 가 loop.env 에 반영되지 않음"
grep -q 'setup-ticket-loop' <<<"$out" && grep -q 'In Codex' <<<"$out" || fail "codex 다음 단계 안내가 없음: $out"
(cd "$X" && node "$KIT/bin/ticket-loop-kit.js" init --yes --agent bogus >/dev/null 2>&1) && fail "모르는 에이전트를 거절해야 한다"
(cd "$N" && node "$KIT/bin/ticket-loop-kit.js" init --yes --backend bogus >/dev/null 2>&1) && fail "모르는 백엔드를 거절해야 한다"
C="$T/npx-cmux"; mkdir -p "$C"; git -C "$C" init -q -b main; git -C "$C" commit -q --allow-empty -m init
(cd "$C" && node "$KIT/bin/ticket-loop-kit.js" init --yes --backend cmux --no-skills --no-github --no-git-credential >/dev/null) || fail "cmux 백엔드 init 실패"
grep -qxF 'BACKEND="${BACKEND:-cmux}"' "$C/.ticket-loop/loop.env" || fail "cmux 선택이 loop.env 에 반영되지 않음"
for l in 'IDLE_STRIKES="${IDLE_STRIKES:-3}"' 'IDLE_RECHECK_SEC="${IDLE_RECHECK_SEC:-30}"' 'BACKGROUND_WAIT_SEC="${BACKGROUND_WAIT_SEC:-900}"' 'BACKGROUND_WAIT_REGEX="${BACKGROUND_WAIT_REGEX:-[0-9]+ shells? still running}"' 'USAGE_LIMIT_WAIT_SEC="${USAGE_LIMIT_WAIT_SEC:-10800}"' 'STALL_SEC="${STALL_SEC:-1800}"'; do
  grep -qxF "# $l" "$C/.ticket-loop/loop.env" || fail "새 loop.env 에 idle 대기 설정(#69) 예시 줄이 없음: $l"
  grep -qF "$l" "$KIT/files/scripts/ticket-loop.sh" || fail "loop.env 예시의 기본값이 루프 스크립트와 다름: $l"
done
grep -q 'WORKTREE_SETUP_CMD' "$C/.ticket-loop/loop.env" || fail "cmux loop.env 에 WORKTREE_SETUP_CMD 안내가 없음"
(cd "$N" && node "$KIT/bin/ticket-loop-kit.js" init --bogus >/dev/null 2>&1) && fail "모르는 인자를 거절해야 한다"
echo "ok  npx 껍질 설치·재실행·백엔드 선택·거절"

# npx 껍질, 플래그 없는 init 의 기본값은 기존 loop.env 의 BACKEND·AGENT 다(#4). tmux 설치본에 init --yes 를 돌리면 tmux 로 가고
# Orca 등록을 시도하지 않으며 Next steps 에 Orca 항목이 없고 "Keeping" 경고도 없다. 명시한 --backend 는 여전히 이긴다(그때만 "Keeping").
# 모르는 이름이면 경고 한 줄 뒤 지금의 기본값(orca·claude)으로 가고 실패하지 않는다. 가짜 orca CLI 는 불리면 표식 파일을 남긴다
E="$T/npx-env"; mkdir -p "$E/.ticket-loop" "$T/fake-orca"; git -C "$E" init -q -b main; git -C "$E" commit -q --allow-empty -m init
printf '#!/usr/bin/env bash\necho called >> "%s"\nexit 1\n' "$T/fake-orca/called" > "$T/fake-orca/orca"; chmod +x "$T/fake-orca/orca"
printf 'BACKEND="${BACKEND:-tmux}"\n' > "$E/.ticket-loop/loop.env"
out="$(cd "$E" && ORCA_CLI="$T/fake-orca/orca" node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential 2>&1)" || fail "loop.env BACKEND=tmux 에서 init --yes 실패: $out"
grep -qF 'Backend: tmux (from .ticket-loop/loop.env)' <<<"$out" || fail "loop.env 의 BACKEND=tmux 가 기본값이 되지 않음: $out"
grep -qE 'Orca Settings|Orca CLI|Registered the repo with Orca|Orca registration|Orca: already' <<<"$out" && fail "tmux 설치본인데 Orca 등록·안내가 나옴: $out"
[[ ! -e "$T/fake-orca/called" ]] || fail "tmux 설치본인데 orca CLI 를 불렀다"
grep -q 'Keeping' <<<"$out" && fail "loop.env 의 값을 그대로 쓰는데 Keeping 경고가 나옴: $out"
grep -qxF 'BACKEND="${BACKEND:-tmux}"' "$E/.ticket-loop/loop.env" || fail "loop.env 의 BACKEND 줄이 바뀜"
grep -qxF 'AGENT="${AGENT:-claude}"' "$E/.ticket-loop/loop.env" || fail "AGENT 줄이 없는 loop.env 에 기본 claude 를 덧붙이지 않음"
# 명시한 --backend orca 가 이긴다: orca 로 진행하고 Keeping BACKEND=tmux 경고, 배너의 Backend 에는 loop.env 표시가 없다
out="$(cd "$E" && node "$KIT/bin/ticket-loop-kit.js" init --yes --backend orca --no-skills --no-github --no-git-credential --no-orca 2>&1)" || fail "--backend orca init 실패: $out"
grep -qE '^▸ Backend: Orca · ' <<<"$out" || fail "--backend orca 가 loop.env 의 tmux 에 밀림: $out"
grep -qF 'Keeping BACKEND=tmux in .ticket-loop/loop.env' <<<"$out" || fail "--backend orca 인데 Keeping BACKEND=tmux 경고가 없음: $out"
grep -qxF 'BACKEND="${BACKEND:-tmux}"' "$E/.ticket-loop/loop.env" || fail "--backend orca 가 loop.env 를 고침"
# AGENT 도 같다(VAR=값 표기도 읽는다): codex 가 기본이 되고 Next steps 도 Codex 기준
E2="$T/npx-env-agent"; mkdir -p "$E2/.ticket-loop"; git -C "$E2" init -q -b main; git -C "$E2" commit -q --allow-empty -m init
printf 'BACKEND=tmux\nAGENT="${AGENT:-codex}"\n' > "$E2/.ticket-loop/loop.env"
out="$(cd "$E2" && node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential 2>&1)" || fail "loop.env AGENT=codex 에서 init --yes 실패: $out"
grep -qF 'Backend: tmux (from .ticket-loop/loop.env) · Agent: Codex CLI (from .ticket-loop/loop.env)' <<<"$out" || fail "loop.env 의 AGENT=codex 가 기본값이 되지 않음: $out"
grep -q 'In Codex' <<<"$out" || fail "AGENT=codex 인데 Codex 다음 단계 안내가 없음: $out"
grep -q 'Keeping' <<<"$out" && fail "AGENT 를 그대로 쓰는데 Keeping 경고가 나옴: $out"
[[ -f "$E2/.codex/rules/ticket-loop.rules" ]] || fail "AGENT=codex 가 install.sh 로 넘어가지 않음"
# loop.env 가 없으면 지금과 같은 기본값(orca·claude)이고 loop.env 표시가 없다
E3="$T/npx-env-none"; mkdir -p "$E3"; git -C "$E3" init -q -b main; git -C "$E3" commit -q --allow-empty -m init
out="$(cd "$E3" && node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential --no-orca 2>&1)" || fail "loop.env 없는 init 실패: $out"
grep -qxF '▸ Backend: Orca · Agent: Claude Code' <<<"$out" || fail "loop.env 가 없는데 기본값이 orca·claude 가 아니다: $out"
# 모르는 이름: 경고 한 줄 뒤 기본값으로 진행, 종료 코드 0, loop.env 는 그대로
printf 'BACKEND="${BACKEND:-zellij}"\nAGENT="${AGENT:-gemini}"\n' > "$E3/.ticket-loop/loop.env"
out="$(cd "$E3" && node "$KIT/bin/ticket-loop-kit.js" init --yes --no-skills --no-github --no-git-credential --no-orca 2>&1)" || fail "모르는 BACKEND 가 loop.env 에 있으면 실패하면 안 된다: $out"
grep -qF 'Ignoring BACKEND=zellij in .ticket-loop/loop.env' <<<"$out" && grep -qF 'Ignoring AGENT=gemini in .ticket-loop/loop.env' <<<"$out" || fail "모르는 loop.env 값에 경고가 없음: $out"
grep -qxF '▸ Backend: Orca · Agent: Claude Code' <<<"$out" || fail "모르는 loop.env 값인데 기본값으로 가지 않음: $out"
grep -qxF 'BACKEND="${BACKEND:-zellij}"' "$E3/.ticket-loop/loop.env" && grep -qxF 'AGENT="${AGENT:-gemini}"' "$E3/.ticket-loop/loop.env" || fail "모르는 값을 init 이 고쳐 씀"
echo "ok  npx 껍질 기본값은 기존 loop.env 의 BACKEND·AGENT(명시 플래그 우선, 모르는 값은 경고 뒤 기본값)"
echo "smoke 통과"
