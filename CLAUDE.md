# 작업 규칙 (Wizard Tower Survivor)

- 답변과 보고는 한국어로 한다. 변경할 때마다 변경 파일, 핵심 동작, 직접 확인하는 테스트 방법을 짧게 알린다.
- **최적화 최우선 (상시 규칙):** 코드를 쓰거나 고칠 때 성능을 가장 먼저 고려한다. 기능이 같다면 더 가벼운 구현을 고른다.
  - 매 프레임/매 적중 경로(`_physics_process`, `_process`, `_draw`, `apply_hit`, `_hit`, 공간 질의)에서는
    Dictionary·Array·문자열 새로 만들기, `duplicate()`, 문자열 이어 붙이기, `Color("hex")` 파싱, 노드 생성/삭제를 하지 않는다.
    → 풀링·재사용 버퍼·상수·캐시를 쓴다. 결과 Dictionary를 재사용할 때는 호출 직후 지역 변수로 옮긴다.
  - 노드 수를 늘리지 않는다: 많은 개체는 Packed 배열 + 노드 하나의 `_draw`(적 탄, 팝업, HUD 바처럼) 또는 기존 풀.
  - 바뀔 때만 갱신한다: 스프라이트 회전·modulate·텍스트는 값이 바뀌는 경우에만 쓴다. 텍스처는 `cache_key`로 한 번 베이크.
  - 탐색은 공간 격자(`EnemyManager.query_circle`/`nearest`)만 쓰고, 전체 순회·물리 엔진은 쓰지 않는다.
  - GDScript는 타입을 명시한다 (`var x: float`, `Array[Enemy]`): 정적 타입이 실행도 빠르다.
  - 성능에 영향이 있는 변경은 전후로 `perf_bench`를 돌려 보고에 수치(평균/최악 µs)를 적는다. 느려졌으면 이유를 적는다.
- **GitHub 업로드 (상시 규칙):** 원격 `https://github.com/hankanstudio81/infinitemagic` (공개 저장소).
  - 기획서·설계 문서(`doc/context/*.md`)는 올리지 않는다 (.gitignore 처리됨).
  - 푸시 전에 `git status`로 새로 추가되는 파일을 확인하고, 올라가도 되는지(기획 문서·개인 정보·키·대용량 파일 여부) 사용자에게 목록으로 알린 뒤 올린다.
- **컨텍스트 로컬 저장:** 프로젝트 컨텍스트(기획서, 설계 문서, 업로드된 참고 파일, 작업 중 만든 스크린샷/보고 자료)는
  모두 `doc/context/`에 원래 파일명 그대로 저장한다. 새 컨텍스트가 생기면 같은 폴더에 추가하고, 다른 곳에 사본을 두지 않는다.
- Godot 4.7: `C:\dev\Godot_v4.7-stable_win64.exe\` 폴더 안의 `Godot_v4.7-stable_win64.exe`(에디터),
  `Godot_v4.7-stable_win64_console.exe`(헤드리스 테스트용).
- 테스트 (종료 코드 = 실패 수):
  - `Godot_v4.7-stable_win64_console.exe --headless --path . res://scenes/tests/spell_compiler_test.tscn`
  - `Godot_v4.7-stable_win64_console.exe --headless --path . res://scenes/tests/combo_scenario_test.tscn`
  - `Godot_v4.7-stable_win64_console.exe --headless --path . res://scenes/tests/progression_test.tscn`
  - `Godot_v4.7-stable_win64_console.exe --headless --path . res://scenes/tests/run_flow_test.tscn`
  - `Godot_v4.7-stable_win64_console.exe --headless --path . res://scenes/tests/arena_smoke_test.tscn`
  - 성능 측정(결과 출력만, 실패 없음): `Godot_v4.7-stable_win64_console.exe --headless --path . res://scenes/tests/perf_bench.tscn`
  - 한 번에: `tools
un_tests.ps1`
- 확정된 규칙: 트리거 오른쪽 슬롯 전체가 하위 주문, 그 변형자 마나는 부모 비용에 미포함. 픽셀 이펙트는 조합 확정 시 `cache_key`로 한 번 베이크.
- **리소스 제작 최적화 (상시 규칙):** 스프라이트·이펙트 리소스는 만들 때부터 가볍게 만든다. 기준은 `doc/context/픽셀-아트-스타일-가이드.md` 11장.
  - 칸은 내용에 딱 맞게 자르고(기준점은 따로 적는다), 같은 프레임은 한 칸만 두고 타임라인으로 재사용한다.
  - 프레임 수는 최소로: 미세한 움직임은 2배 길게 잡고, 주기가 반복되면 한 주기만 넣는다.
  - 반투명은 그림자·후광 등 꼭 필요한 곳만, 알파 단계는 2~3개로 줄인다. 계속 도는 장식 입자는 넣지 않는다.
  - PNG는 인덱스 팔레트(무손실)로 저장하고, 전후 크기(파일·VRAM·프레임 수)를 보고에 적는다.
- **모바일 환경 고려 (상시 규칙):** 모든 기능은 데스크톱 + 모바일(웹 브라우저/itch.io 모바일 포함)에서 동작해야 한다.
  - 입력: 키보드 전용 기능을 만들지 않는다. 모든 조작에 터치 대응(가상 조이스틱, 화면 버튼)을 함께 만든다. 버튼은 최소 약 40px(360×640 기준) 크기.
  - 화면 모드 2종을 유지한다 (`scripts/arena/display_mode.gd`): MOBILE(세로) / DESKTOP(가로), F2·MODE 버튼으로 전환.
    새 UI는 두 모드 모두에서 확인한다.
  - 모바일 화면: **세로(portrait) 고정**, 기준 뷰포트 360×640, `stretch aspect=expand`로 9:16~9:20 비율에서 UI가 잘리지 않게 앵커로 배치한다.
    한 손 조작 기준: 이동은 화면 중·하단 플로팅 조이스틱, 버튼은 하단(엄지 닿는 곳).
  - 성능: 모바일 GPU/CPU를 기준으로 상한(효과 300개 등)을 잡고, Compatibility 렌더러·풀링·셰이더 최소화를 유지한다.
  - 보고할 때 모바일에서 확인하는 방법(터치 에뮬레이션 등)도 함께 적는다.
