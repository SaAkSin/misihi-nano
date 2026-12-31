# AI 에이전트의 지침

아띠 스튜디오의 프로젝트이자 패키지입니다. 아띠 스튜디오 저장소(`SaAkSin/arti-studio`)의 `templates/AGENTS.md`와 `docs/package-authoring.md`를 따릅니다.

- 고친 뒤에 `ARTI_STUDIO=<아띠 스튜디오의 폴더> tests/run.sh`를 실행합니다.
- 도구와 시험도 Pascal로 씁니다. 시험은 `tests/Unit`과 `tests/Feature`에 DUnit으로 둡니다.
- GPL인 Toro의 코드를 보거나 옮기지 않습니다. 규격만 봅니다.
- `src/Misihi.Kernel.pas`는 표준 라이브러리가 시작하기 전에 돌므로 그것을 쓰지 않습니다.
- 소스의 주석은 영어로, 문서와 커밋 메시지는 한국어로 씁니다.
- 버전 태그는 사용자가 정합니다.
