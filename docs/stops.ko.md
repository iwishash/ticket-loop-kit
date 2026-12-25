# 루프가 멈출 때

[README](../README.ko.md) · [English](stops.md)

## 알림: Slack과 GitHub 멈춤 기록

자리를 비운 사이 루프가 끊겨도 밖에서 알 수 있게 두 갈래로 남긴다.

- **Slack(알림)**: `SLACK_WEBHOOK_URL`이 있으면 루프 시작, 티켓 완료, 멈춤, 루프 종료를 채널에 올린다. 멈춤에는 사유와 로그 끝 12줄(워커 화면 꼬리 포함)이 붙고, `SLACK_MENTION`이 있으면 그 멘션이 앞에 붙는다(Ctrl-C로 멈춘 것은 빼고).
- **GitHub(기록)**: 티켓 처리 중 멈추면 그 이슈에 코멘트(사유, 머신, PR, 워크트리, 루프 자신의 로그 끝 30줄)를 달고 `loop-stopped` 라벨(`STOPPED_LABEL`)을 붙인다. 루프는 본인 계정으로 쓰므로 GitHub는 본인에게 알리지 않는다. 알림이 아니라 기록이다. 대상 선택은 이 라벨을 보지 않고, 루프가 그 티켓을 병합하면 뗀다. 워커 화면은 공개 저장소에 올리지 않으려고 코멘트에서 뺀다.

멈춤은 어떻게 끝나든 한 번 보고된다: 멈추는 조건(PR 없이 멈춤, 타임아웃, 수리 소진 등), 터미널 창 닫힘, Ctrl-C, `kill`, `set -e`에 걸린 명령(네트워크가 끊겨 `git fetch`·`gh`가 실패하는 등). `kill -9`, 전원 꺼짐, 잠자기는 스크립트가 아무것도 보내지 못해 잡지 못한다.

**PR 없이 멈춤(`worker_no_pr`).** 워커가 PR 없이 `IDLE_STRIKES`번(기본 3) 연달아 idle이거나 확인 창에 머물면 멈춘다. 백그라운드 셸을 기다리며 턴을 끝낸 워커(화면에 `1 shell still running` — `BACKGROUND_WAIT_REGEX`)는 같은 화면으로 `BACKGROUND_WAIT_SEC`(기본 900초)까지 기다린 뒤에야 세기 시작한다. idle 신호가 없는데 세션 기록·워크트리·화면이 `STALL_SEC`(기본 1800초) 동안 그대로인 워커에게는 한 번 알리고, 그 뒤에도 `STALL_SEC` 동안 그대로면 티켓 제한 시간을 기다리지 않고 정체로 멈춘다(`worker stalled (no session/worktree/screen change for 30m, nudged at …, last progress …)`, 수리 중에도 같다). 멈춘 뒤에도 워커는 계속 돌아 루프 밖에서 PR을 열 수 있고, 루프는 열린 PR을 이어받지 않는다. 사유에 그 안내가 붙으니 다시 돌리기 전에 PR이 있는지 본다. 기다리는 폭은 `IDLE_STRIKES`·`IDLE_RECHECK_SEC`·`BACKGROUND_WAIT_SEC`·`STALL_SEC`로 바꾼다([루프 돌리기](loop.ko.md)).

**사용량 한도(`usage_limit`).** 워커가 에이전트의 사용량 한도에 걸려도 바로 멈추지 않는다. Claude Code가 재설정 시각에 워커를 이어 가므로, 루프는 한 번 알리고(`Ticket loop waiting — usage limit`) `USAGE_LIMIT_WAIT_SEC`(기본 3시간)까지 워커가 이어 가기를 기다린다. 그 시간을 넘겨야 `usage_limit`로 멈춘다 — 사유에 `(waited 3h)`가 붙고 수습 세션은 띄우지 않는다. 기다린 시간은 티켓 제한 시간에 세지 않는다. `USAGE_LIMIT_WAIT_SEC=0`이면 바로 멈춘다. 수습 세션이 한도에 걸리면 기다리지 않고 바로 멈춘다.

Slack 설정(컴퓨터마다 한 번):

1. <https://api.slack.com/apps> → **Create New App** → **Blank app**(예전 화면의 From scratch) → 이름(예 `ticket-loop`)과 워크스페이스.
2. 이어지는 마법사에서 **Bot scopes**에 `incoming-webhook` 하나만 넣고(User scopes·이벤트는 비운다) **Create and Install** → 웹후크를 위한 채널(예 미리 만든 비공개 `#ticket-loop`, 본인이 들어가 있어야 목록에 보인다) → **허용**. **Go to App Settings** → 왼쪽 **Incoming Webhooks**의 "Webhook URLs for Your Workspace"에서 URL을 복사한다(Slack CLI 안내는 필요 없다). 예전 화면이면 **Incoming Webhooks** → **Activate Incoming Webhooks** → **Add New Webhook**으로 같은 URL을 만든다. 워크스페이스가 앱 설치를 제한하면 관리자 승인이 필요하다.
3. 나온 URL을 커밋하지 않는 기계별 설정 파일에 둔다. 저장소 `loop.env`는 커밋되므로 쓰지 않는다(거기 있으면 시작할 때 경고한다). URL만 있으면 누구나 그 채널에 글을 쓸 수 있다.
   ```bash
   mkdir -p ~/.config/ticket-loop
   cat >> ~/.config/ticket-loop/loop.env <<'EOF'
   SLACK_WEBHOOK_URL="${SLACK_WEBHOOK_URL:-https://hooks.slack.com/services/T…/B…/…}"
   SLACK_MENTION="${SLACK_MENTION:-<@U012AB3CD>}"   # 선택: Slack 프로필 → ⋮ → Copy member ID
   EOF
   chmod 600 ~/.config/ticket-loop/loop.env
   ```
   이 파일은 그 컴퓨터의 모든 저장소에 적용되고(`XDG_CONFIG_HOME`을 따른다), 저장소 `loop.env`보다 먼저 읽혀 이긴다.
4. 폰 알림: 채널 알림을 "모든 새 메시지"로 두거나, "멘션만"으로 두고 `SLACK_MENTION`으로 멈출 때만 울리게 한다.
5. 확인: 루프 시작 줄에 `notifications: desktop + Slack`이 보이고 채널에 "Ticket loop started"가 올라온다. `--dry-run`은 보내지 않는다.

## 무인 수습: 루프가 멈춘 이유를 먼저 고쳐 본다

멈춤을 알아채고 붙기까지가 고치는 시간보다 길다. rental-portal spec #96에서 병합 뒤 검증이 15:43에 실패했고, 고친 것은 테스트 기대값 3줄이었는데 루프가 다시 돈 것은 19:08이었다. 그래서 `LOOP_TRIAGE=1`(기본)이면 아래 네 경우에 바로 멈추지 않는다. 멈춤 기록을 쓰고, **수습 세션**(워커와 같은 길로 새 워크트리 `loop-triage-N-<시각>`에 띄운 에이전트)에 `/loop-triage <기록>`을 시킨 뒤, 잠금을 쥔 채 판정 파일(`resume` 또는 `halt`)을 기다린다. Slack에는 "수습 시작"과 결과가 간다.

| 멈출 일 | 수습 세션 | `resume`이면 루프가 |
|---|---|---|
| 병합 뒤 검증 실패(재실행 포함) | 실패를 병합된 PR의 diff와 대조해 테스트 기대값이나 코드를 고치고, 실패한 테스트 파일만 돌린 뒤 기본 브랜치로 수정 PR. 무관한 시간 초과면 다시 돌려 보고 플레이크로 판정 | 수정 PR에 `loop-triage` 라벨을 붙이고 CI 뒤 병합, 병합된 브랜치로 검증을 다시 돌려(`post-merge-N-after-triage.log`) 통과하면 이어 감 |
| 수리를 다 쓴 CI 실패·충돌, 새 커밋 없이 끝난 수리 뒤에도 CI 실패 | 티켓 PR의 브랜치에 고쳐 push. 번들 크기 천장 같은 임계값은 티켓 변경으로 정당하게 늘어난 경우에만 근거를 PR 코멘트로 남기고 올린다. CI 인프라 오류면 `gh run rerun --failed` | 그 PR의 충돌·CI 확인부터 이어 감 |
| `WORKTREE_SETUP_CMD` 실패(cmux·tmux) | 준비를 재현하고 저장소 스크립트·lockfile을 고쳐 수정 PR, 일시 장애면 수정 없이 | 수정 PR을 병합하고 워커 워크트리(메인 체크아웃도 기본 브랜치면 — 로컬 변경을 덮는 merge는 git이 거부한다)를 fast-forward한 뒤 준비를 다시 돌림 |
| 워커가 PR 없이 멈춤 | 진단만: 무엇에 막혔는지 요약한다. 워커의 질문에 답하지 않는다 | (언제나 멈춤) |

처음부터 다시 실행하지 않고 멈춘 자리에서 이어 간다 — 새로 실행하면 PR이 열렸거나 담당자가 붙은 티켓을 건너뛰기 때문이다. `halt`, 판정 없음(시간 초과·idle), 수정 PR 실패, 이어 간 뒤 같은 멈춤이면 판정 요약을 사유 끝에 붙여 멈추고(Slack 멘션) 수습 워크트리는 남긴다. 한 실행에 `TRIAGE_MAX`번(기본 1), 같은 멈춤에는 한 번. `TRIAGE_TIMEOUT_SEC`(기본 3600)이 세션 하나의 상한이다.

수습 세션은 기본 브랜치에 커밋된 `loop-triage` 스킬을 쓰므로 키트 설치 PR이 병합되기 전에는 띄우지 않는다(시작 줄에 적는다). 메인 체크아웃과 키트 소유 파일은 고치지 않는다: 루프 버그는 멈춤 기록 옆에 키트 버그 보고서(`<id>.kit-bug.md`)를 쓰고 멈춘다 — 이 저장소의 로그·코드가 (공개) 키트 저장소로 저절로 나가지 않게, 올리는 건 사람이 한다. 병합된 PR에서 인용한 근거 없이 테스트를 약하게 만들지 않고, 병합하지 않으며, 이 머신의 프로세스·운영 환경·비밀 값을 건드리지 않는다. 그 밖의 멈춤(티켓 타임아웃, 터미널 끊김, 에이전트 기동 실패, 병합 실패, 신호, `set -e`)은 수습하지 않는다 — 안전하게 이어 갈 수 있는 자리가 아니다.

수습했든 안 했든 멈출 때마다 `.ticket-loop/stops/<id>.json`(사유, 이슈, PR, 로그 경로, 워크트리, 다시 실행할 명령 — 번호를 지정한 실행이면 아직 끝내지 않은 번호만, 멈춘 티켓부터)이 남고 이슈 코멘트에 그 id가 적힌다. 직접 이어받으려면 그 저장소의 에이전트 세션에서 `/loop-triage <id>`(Codex는 `$loop-triage`)를 부른다. 기록과 앞선 판정을 읽고, 병합 전에는 묻는다.

**루프 밖에서 병합했을 때(멈춘 티켓, `--no-merge`로 남긴 티켓).** 멈춘 워커를 직접 이어받아 PR을 병합했거나, `--no-merge`로 CI 통과까지만 돌린 티켓(병합 대기)의 PR을 병합했으면 정리는 루프가 한다. 루프는 해결 표시가 없는 멈춤 기록과 병합 대기 기록을 훑는다. 병합 대기 기록은 `--no-merge` 실행이 티켓마다 CI 통과 뒤 남기는 파일이다(`.git/ticket-loop-awaiting-merge/<id>.json` — 이슈, PR, 워크트리, 백엔드 워크스페이스, CI 확인 head. git 디렉터리 안이라 커밋되지 않고 `git status`에 뜨지 않는다). 멈춤이 아니므로 멈춤 기록·알림·`loop-stopped` 라벨이 없고 `/loop-triage`가 읽지 않는다. 이슈가 닫혔고 그 티켓의 PR이 병합된 기록에는 직접 병합했을 때와 같은 정리를 돌린다 — 백엔드 워크스페이스(그 안에 살아 있는 워커 프로세스 포함), 워커 워크트리, 로컬·원격 브랜치, `loop-stopped`·`in-review` 라벨. 그 병합을 병합 뒤 검증 창에 넣고, 그 병합이 스펙을 끝냈으면 스펙도 닫는다. 병합 대기 티켓의 병합은 기록의 CI 확인 head와 함께 창에 들어가, `POST_MERGE_SKIP_SAME_TREE=1`이면 기본 브랜치 끝의 트리가 그 head의 트리와 같을 때 검증을 건너뛴다(앞서 다른 PR이 병합돼 트리가 다르면 돈다). 로그에 티켓마다 한 줄이 남고(`#N: PR #M was merged outside the loop after the stop — cleaned up …; queued for the post-merge check`, 병합 대기 티켓은 `after --no-merge`), 기록에 `resolved_at`·`resolution`(`merged-outside-loop`, 루프가 직접 병합한 티켓이면 `merged-by-loop`)이 적혀 다음 훑기는 다시 보지 않는다. `--dry-run`은 무엇을 할지만 찍는다. PR이 아직 열려 있거나 병합 없이 닫힌 티켓, 병합됐는데 이슈가 열려 있는 티켓은 건드리지 않는다.

훑는 때는 셋이다: 시작할 때(대상 조회 전), 티켓 하나가 끝나고 다음 티켓을 시작하기 전, 실행 끝(끝 검증 전). 번호 여럿을 `--no-merge`로 돌리며 도는 동안 앞 PR을 병합하면 그 실행이 정리한다. 훑기는 병합을 창에 넣기만 한다 — 검증은 평소 규칙대로 창이 찼을 때(루프의 다음 병합 뒤)나 실행 끝에 돈다. `--no-merge` 실행은 루프가 병합하지 않으므로, 도는 동안 사람이 병합한 것들은 실행 끝에 한 번 검증된다. 대상이 없는 실행이면 시작할 때의 훑기 뒤 바로 검증한다. 훑기는 루프를 멈추지 않는다: GitHub 조회가 실패하면 경고 한 줄 뒤 그 기록을 건너뛰고 다음 훑기가 다시 본다. 병합 대기 티켓을 정리할 때 백엔드 앱(cmux·Orca)이 떠 있는데 답하지 않으면 그 티켓도 다음 훑기로 미룬다 — 워크스페이스를 닫지 못한 채 git 쪽만 지우지 않는다.

워크트리는 두 경우를 다르게 다룬다. 멈춘 티켓의 워크트리는 커밋하지 않은 변경이 있어도 함께 지운다. 병합 대기 티켓의 워크트리는 사람이 이어 쓰라고 남긴 것이라 지우기 전에 본다. 커밋 안 된 변경(추적 파일의 변경, 무시되지 않는 미추적 파일)이나 병합된 PR의 head에 없는 커밋(올리지 않은 커밋)이 있으면 그 티켓의 워크스페이스·워크트리·로컬·원격 브랜치를 모두 그대로 두고 경고 한 줄을 남긴다(`#N: PR #M was merged outside the loop after --no-merge, but its worktree … has 2 uncommitted files (…) — leaving the workspace, the worktree and the branches as they are …`, 한 실행에 티켓마다 한 번). 그때도 라벨을 떼고 스펙을 닫고 병합을 창에 넣으며(한 번만), 기록은 미해결로 남는다. 워크트리가 PR head 그대로 깨끗해지거나(그 작업을 stash 하거나 다른 브랜치로 올리거나 버린다) 워크트리를 직접 지우면 그 뒤의 훑기가 나머지를 정리한다. 병합 뒤에 그 워크트리에서 커밋만 해 두면 계속 남긴다 — 정리는 그 티켓의 로컬 브랜치와 PR의 원격 브랜치를 지우므로 그 커밋이 함께 사라지기 때문이다(이유가 바뀌면 경고를 한 번 더 남긴다). HEAD가 PR head보다 뒤처졌을 뿐이면(GitHub의 "Update branch") 남길 이유가 아니다.

0.9.37까지의 `--no-merge`가 남긴 티켓은 기록이 없어 훑지 않는다. 아래 `ticket-state.sh`가 찍는 명령으로 손 정리한다.

티켓 하나를 손으로 볼 때는 `bash scripts/ticket-state.sh N`을 쓴다. 이슈·PR·브랜치·워크트리에 더해 워커 세션(그 워크트리의 백엔드 워크스페이스와 에이전트 프로세스 — 디렉터리가 지워졌어도 경로로 찾는다)을 보이고, PR이 병합됐는데 남은 것이 있으면 루프와 같은 순서(워크스페이스 → 워크트리 → 브랜치)의 정리 명령을 찍는다. 찍기만 하고 지우지는 않는다. 미해결 병합 대기 기록이 있는 티켓이면 `== 병합 대기` 칸에 `--no-merge`로 남긴 티켓이라는 것과 기록의 PR 상태(열림·병합됨·병합 없이 닫힘)를 보이고, 훑기가 남길 워크트리면 그 이유도 한 줄로 보인다.
