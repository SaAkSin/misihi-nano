# misihi-nano

아직 시제품입니다.

Pascal 모듈 하나를 운영체제 없이 작은 VM으로 부팅합니다. [Toro](https://github.com/torokernel/torokernel)의 생각을 따르지만, 그 코드는 보지 않고 규격만 보고 썼습니다.

| 폴더 | 내용 |
| --- | --- |
| `src` | VM 안에서 도는 커널(`Misihi.Kernel`)과 모듈이 쓰는 유닛(`Misihi.Module`) |
| `modules` | 모듈. `Picture`는 사진의 썸네일을 만듭니다. |
| `host` | 앱이 쓰는 유닛. `Misihi.Machine`이 모듈을 띄우고 부릅니다. |
| `MisihiNano.dpr` | 터미널에서 모듈을 부르는 프로그램. 아띠 스튜디오로 여는 프로젝트입니다. |
| `tests` | `Unit`과 `Feature`의 DUnit 시험 |

프로젝트의 이름은 misihi-nano이고, 코드의 유닛은 `Misihi.`로 시작합니다. Pascal의 이름에는 `-`를 쓸 수 없습니다.

## 준비

x86-64 리눅스에서 Free Pascal 3.2.4, `binutils`, `binutils-aarch64-linux-gnu`, `qemu-system-x86`, `qemu-system-arm`이 필요합니다. ARM64 모듈에는 교차 컴파일러도 있어야 합니다. Free Pascal 3.2.4의 소스 폴더에서 만듭니다.

```sh
make crossall crossinstall CPU_TARGET=aarch64 OS_TARGET=linux \
  BINUTILSPREFIX=aarch64-linux-gnu- INSTALL_PREFIX=/opt/fpc-a64
```

다른 곳에 설치했으면 환경 변수 `FPC_A64`에 그 폴더를 적습니다.

## 빌드하고 써 보기

```sh
scripts/build.sh          # x86-64만 만들려면 scripts/build.sh x86_64
build/MisihiNano thumbnail build/x86_64/Picture 사진.jpg 작은사진.jpg
build/MisihiNano call build/aarch64/Picture.img about
```

앱에서는 이렇게 부릅니다.

```pascal
Machine := TMachine.Create('build/x86_64/Picture');
try
  Answer := Machine.Call('echo', 'hello', 5000);
finally
  Machine.Free;
end;
```

| 예외 | 뜻 |
| --- | --- |
| `EModuleFailed` | 모듈의 함수가 예외를 냈습니다. 모듈은 계속 쓸 수 있습니다. |
| `EModuleGone` | 메모리 오류 등으로 VM이 꺼졌습니다. 커널이 남긴 이유가 함께 나옵니다. |
| `EModuleTimeout` | 정한 시간(밀리초)을 넘겨 VM을 껐습니다. |

리눅스에서 `TModuleProcess`를 쓰면 같은 x86-64 모듈을 VM 없이 프로세스로 띄웁니다. 모듈의 오류를 찾을 때 씁니다.

## 속도

Mac에서는 환경 변수 `MISIHI_ACCELERATOR=hvf`를 주면 같은 종류의 CPU로 만든 모듈을 에뮬레이션 대신 실제 가상화로 띄웁니다. `TMachine.Create`의 세 번째 값도 같습니다. 재는 명령은 `build/MisihiNano bench <모듈> [사진]`입니다.

| Apple M1, ARM64 모듈 | 실제 가상화 | 에뮬레이션 |
| --- | --- | --- |
| 시작부터 첫 답까지(20번의 중앙값) | 32ms | 44ms |
| 호출 한 번 | 0.07ms | 0.12ms |
| 4000×3000 JPEG 썸네일(한 번) | 0.4초 | 5.0초 |

## 시험

```sh
ARTI_STUDIO=<아띠 스튜디오의 폴더> tests/run.sh
```

아띠 스튜디오에서는 `MisihiNano.dpr`을 열고 `Alt+F9`를 누릅니다. 먼저 `scripts/build.sh`로 모듈을 만들어 두어야 합니다.

## 아직 안 되는 것

- KVM과 Firecracker에서는 실행하지 않았습니다. x86-64 커널은 KVM의 시계를 아직 읽지 못합니다.
- 모듈은 리눅스에서만 빌드합니다. 다른 컴퓨터에서는 만든 파일을 `build`의 같은 자리에 복사합니다.
- `Misihi.Machine`은 유닉스 소켓을 써서 윈도우즈에서 컴파일되지 않습니다.
- VM을 미리 띄워 두기와 새 버전으로 바꾸기는 없습니다.

## 라이선스

[MIT](LICENSE)
