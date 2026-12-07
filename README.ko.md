# mac-cleanup

데이터를 위험에 빠뜨리지 않고 맥의 디스크 용량을 확보해 주는 에이전트 스킬입니다.

[English README](README.md)

코딩 에이전트에게 "맥 용량이 부족해, 정리 좀 도와줘"라고 말하면 스캔한 뒤 무엇을 지울 수 있는지, 지우면 무엇을 잃는지 보여 주고, 승인한 항목만 삭제합니다. [Claude Code](https://claude.com/claude-code)와 Agent Skills 형식을 지원하는 에이전트에서 동작하며, 스크립트만 터미널에서 따로 써도 됩니다.

## 기능

- **스캔**: 알려진 위치 약 60곳의 크기를 잽니다.
  - Xcode DerivedData, 기기 지원 파일, 시뮬레이터, SwiftPM, CocoaPods
  - npm, pnpm, Yarn, Bun, Deno, pip, uv, Poetry, Go, Cargo, Gradle, Maven, Homebrew
  - Chrome, Edge, Brave, Arc, Firefox 캐시
  - VS Code, Cursor, Slack, Discord, Notion, Figma 등 Electron 앱의 캐시 폴더
  - Playwright, Cypress, Puppeteer 브라우저, Adobe 미디어 캐시, 오래된 로그, 휴지통
  - 보고만 하는 항목: 로컬 AI 모델(Ollama, Hugging Face, LM Studio), 구버전 언어 런타임, Docker, 아이폰 백업
- **3단계 분류**: 무엇에 동의하는지 알 수 있도록 모든 항목을 등급으로 나눕니다.

  | 등급 | 의미 | 예시 |
  | --- | --- | --- |
  | safe | 자동으로 다시 만들어집니다. 다음 빌드나 다운로드가 느려질 뿐입니다. | DerivedData, npm 캐시 |
  | review | 용량은 확보되지만 잃는 것이 있습니다. 하나씩 확인합니다. | Xcode 아카이브, 시뮬레이터 앱 데이터 |
  | manual | 보고만 합니다. 방법을 안내할 뿐 스크립트가 지우지 않습니다. | AI 모델, 아이폰 백업, Docker 볼륨 |

- **안 쓰는 파일 추천**: 대용량 파일, 중복 파일, 설치 파일, 화면 기록, 오래된 다운로드, 몇 달째 손대지 않은 프로젝트의 `node_modules` 같은 빌드 폴더, 반년 넘게 열지 않은 앱.
- **내 파일은 휴지통으로**: 사용자 파일은 삭제하지 않고 휴지통으로 옮기므로 언제든 되돌릴 수 있습니다.

## 안전장치

에이전트나 사용자가 실수해도 데이터까지 닿지 않도록 만들었습니다.

- **기본이 dry-run**: `--apply`를 붙이지 않으면 아무것도 바뀌지 않습니다.
- **허용 목록만**: `clean.sh`는 고정된 표에 있는 대상 이름만 받고, 경로는 받지 않습니다.
- **sudo 없음**: root로는 실행을 거부하고, 홈 폴더 밖으로 나가지 않습니다.
- **심볼릭 링크를 따라가지 않음**: 캐시 폴더가 링크이거나 링크를 거쳐야 닿는 경우 건너뜁니다.
- **애플 시스템 캐시는 제외**: Containers, 키체인, 메일, 메시지, 사진도 건드리지 않습니다.
- **앱 데이터는 건드리지 않음**: 앱 폴더 안에서는 이름이 정해진 캐시 폴더(`Cache`, `Code Cache`, `GPUCache` 등)만 비우고, 설정·로그인·데이터베이스는 그대로 둡니다.
- **실행 중인 앱 보호**: 앱이 열려 있으면 그 앱의 캐시는 건너뜁니다.
- **테스트 포함**: `tests/run.sh`가 임시 홈 디렉터리에서 모든 안전장치를 검증합니다.

자세한 내용: [references/targets.md](skills/mac-cleanup/references/targets.md)

## 설치

[skills CLI](https://github.com/vercel-labs/skills) 사용:

```bash
npx skills add jooyoungho/mac-cleanup-skill
```

직접 복사:

```bash
git clone https://github.com/jooyoungho/mac-cleanup-skill.git
cp -R mac-cleanup-skill/skills/mac-cleanup ~/.claude/skills/
```

설치 후 에이전트에게 용량 확보를 요청하거나, Claude Code에서 `/mac-cleanup`을 입력합니다.

## 스크립트만 쓰기

```bash
cd skills/mac-cleanup/scripts

./scan.sh                                   # 확보 가능한 용량 확인 (읽기 전용)
./clean.sh --all-safe                       # safe 등급 전체 정리 미리 보기
./clean.sh --apply --all-safe               # 실제 정리
./clean.sh --apply xcode-derived-data npm-cache
./clean.sh --apply cache:com.spotify.client # 특정 앱의 캐시 폴더 하나

./suggest.sh                                # 크고 중복되고 오래된 파일 추천 (읽기 전용)
./suggest.sh --min-size 200 --days 180
./trash.sh --apply ~/Projects/old-app/node_modules
```

## 요구 사항

- macOS 기본 bash 3.2로 동작합니다. 따로 설치할 것이 없습니다.
- 선택 사항: 휴지통과 아이폰 백업 크기까지 재려면 터미널에 전체 디스크 접근 권한이 필요합니다. 나머지는 권한 없이 동작합니다.

## 한계

- "안 쓰는 파일"은 크기와 날짜로 추정한 것입니다. 지우기 전에 하나씩 확인하세요.
- 앱의 마지막 실행 날짜는 Spotlight 기록에 의존하며, 기록이 없는 앱도 있습니다.
- 시뮬레이터 관련 대상은 Xcode 전체 설치가 필요합니다. Command Line Tools만 있으면 건너뜁니다.

## 개발

```bash
tests/run.sh                                   # 임시 홈 디렉터리에서 안전성 테스트
shellcheck -x --severity=warning skills/mac-cleanup/scripts/*.sh tests/run.sh
```

정리 대상을 추가하려면 `skills/mac-cleanup/scripts/lib.sh`의 표에 한 줄을 넣고, `references/targets.md`에 설명을 쓰고, 테스트를 추가합니다. 해당 도구가 사용자 개입 없이 다시 만들어 주는 것만 safe 등급에 넣습니다.

## 라이선스

[MIT](LICENSE)
