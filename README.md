# misihi-nano

아직 시제품입니다.

Pascal 모듈 하나를 운영체제 없이 작은 VM으로 부팅합니다. [Toro](https://github.com/torokernel/torokernel)의 생각을 따르지만, 그 코드는 보지 않고 규격만 보고 썼습니다.

| 폴더 | 내용 |
| --- | --- |
| `src` | VM 안에서 도는 커널(`Misihi.Kernel`)과 모듈이 쓰는 유닛(`Misihi.Module`) |
| `modules` | 모듈. `Picture`는 사진의 썸네일을 만듭니다. |
| `host` | 앱이 쓰는 유닛. `Misihi.Pool`은 모듈을 미리 띄워 두고 새 버전으로 핫스왑합니다. `Misihi.Machine`은 VM 하나를 다룹니다. `Misihi.Modules`는 앱과 함께 배포한 모듈을 이름으로 부릅니다. |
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

앱에서는 모듈의 폴더로 풀을 만들고, 여러 스레드에서 부릅니다. 프로그램의 첫 유닛은 `cthreads`여야 합니다.

```pascal
Pool := TModulePool.Create('build/modules/Picture', '{"memory": 256, "timeout": 5000, "warm": 2}');
Answer := Pool.Call('thumbnail', Data);
Pool.HotSwap('새 버전의 폴더');
```

## 모듈의 폴더와 설정

폴더에는 CPU별 모듈 파일과 `module.json`이 있습니다. 예는 [modules/Picture.json](modules/Picture.json)입니다. 아래 표의 값은 실행하는 쪽에서 JSON으로 바꿀 수 있습니다. 모르는 이름이나 틀린 값은 오류가 됩니다.

| 이름 | 뜻 | 정하지 않으면 |
| --- | --- | --- |
| `memory` | VM 하나의 메모리(MB) | 128 |
| `timeout` | 호출의 시간 제한(밀리초). 빈 VM을 기다린 시간도 들어갑니다. | 10000 |
| `warm` | 미리 띄워 둘 VM의 수 | 1 |
| `max` | 동시에 띄울 VM의 수. `warm`보다 작으면 `warm`과 같습니다. | 4 |
| `calls` | VM 하나를 이만큼 부른 뒤 새것으로 바꿉니다. 0이면 바꾸지 않습니다. | 0 |
| `accelerator` | `auto`는 실제 가상화를 쓸 수 있으면 쓰고, 아니면 에뮬레이션으로 돕니다. `kvm`과 `hvf`는 그것만 쓰고, 빈 값은 에뮬레이션입니다. | `auto` |

`name`, `version`, `files`, `functions`는 꼭 적습니다. `functions`에 없는 함수는 부를 수 없습니다. `check`에 함수를 적으면 VM을 쓰기 전에 빈 데이터로 불러 봅니다.

배포하기 전에 `build/MisihiNano check <폴더> [설정]`으로 모듈이 뜨는지 볼 수 있습니다.

## 배포한 모듈 부르기

아띠 스튜디오의 배치 다이어그램에서 앱과 이은 모듈은 앱과 함께 서버에 올라갑니다. 앱에서는 `Misihi.Modules`로 다이어그램의 이름을 부릅니다. 폴더와 설정은 이 유닛이 찾습니다.

```pascal
Thumbnail := CallModule('picture', 'thumbnail', Data);
```

프로그램 옆의 `misihi/modules.json`을 읽고, 모듈은 처음 부를 때 띄웁니다. 시작할 때 모두 띄우려면 `DeployedModules.Start`를 부릅니다. 다이어그램에서 잇지 않은 모듈을 부르면 `EModule`이 납니다. 다른 폴더를 쓰려면 환경 변수 `MISIHI_MODULES`에 적습니다.

## 모듈 핫스왑

`HotSwap`은 앱을 끄지 않고 모듈을 새 버전으로 바꿉니다. 같은 폴더에 다른 설정만 주어도 됩니다.

1. 새 버전의 VM을 `warm`만큼 띄우고 `functions`와 `check`를 확인합니다. 실패하면 예외가 나고 쓰던 버전이 계속 일합니다.
2. 새 호출과 기다리던 호출을 새 버전으로 보냅니다.
3. 옛 버전의 VM은 하던 호출을 마치면 꺼집니다.

아띠 스튜디오의 배치 다이어그램에서 **Hot Swap**을 누르면 배포한 앱의 모듈도 이렇게 바뀝니다. `Misihi.Modules`가 새 폴더를 1초 안에 알아채고 파일이나 설정이 달라진 모듈만 바꿉니다. 하나라도 뜨지 않으면 모두 옛 버전으로 돌아갑니다. 앱에서 할 일은 없습니다.

모듈이 메모리에 둔 값은 새 버전으로 이어지지 않습니다. 바꾸는 동안에는 두 버전의 VM이 함께 메모리를 씁니다. 모듈 파일은 복사해 두고 쓰므로 같은 폴더에 새 버전을 덮어써도 됩니다.

## VM 하나만 쓰기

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
| `EModuleBusy` | 시간 안에 빈 VM이 없었습니다. 함수를 시작하지 않았으므로 다시 불러도 됩니다. 풀에서만 납니다. |

풀은 꺼진 VM을 새것으로 채우지만, 같은 호출을 저절로 다시 하지는 않습니다.

리눅스에서 `TModuleProcess`를 쓰면 같은 x86-64 모듈을 VM 없이 프로세스로 띄웁니다. 모듈의 오류를 찾을 때 씁니다.

## 속도

실제 가상화는 컴퓨터와 같은 종류의 CPU로 만든 모듈에만 됩니다. 풀은 되는 곳에서 저절로 씁니다. 터미널에서는 `MISIHI_ACCELERATOR`에 `hvf`(Mac)나 `kvm`(리눅스)을 적고, `TMachine.Create`에서는 세 번째 값으로 정합니다. 재는 명령은 `build/MisihiNano bench <모듈> [사진]`입니다.

| Apple M1, ARM64 모듈 | 실제 가상화 | 에뮬레이션 |
| --- | --- | --- |
| 시작부터 첫 답까지(20번의 중앙값) | 32ms | 44ms |
| 호출 한 번 | 0.07ms | 0.12ms |
| 4000×3000 JPEG 썸네일(한 번) | 0.4초 | 5.0초 |

| Ryzen 5 7500F, Rocky Linux 10.3, x86-64 모듈 | 실제 가상화 | 에뮬레이션 |
| --- | --- | --- |
| 시작부터 첫 답까지(20번의 중앙값) | 40ms | 67ms |
| 호출 한 번 | 0.03ms | 0.05ms |
| 4000×3000 JPEG 썸네일 | 0.5초 | 4.1초 |

## QEMU

리눅스에서 실제 가상화를 쓰려면 앱의 계정이 `/dev/kvm`을 읽고 쓸 수 있어야 합니다. Rocky Linux와 RHEL에서는 `sudo dnf install qemu-kvm-core`로 설치합니다. 이 QEMU에는 가벼운 기계(microvm)가 없어 일반 PC로 띄우므로 시작이 조금 더 걸립니다. 다른 QEMU를 쓰려면 `MISIHI_QEMU`에 그 파일을 적습니다. 파일 이름이 `qemu-kvm`이면 일반 PC로 띄웁니다.

## 시험

```sh
ARTI_STUDIO=<아띠 스튜디오의 폴더> tests/run.sh
```

`MISIHI_CPUS=x86_64`를 주면 한 종류의 CPU만 시험합니다.

아띠 스튜디오에서는 `MisihiNano.dpr`을 열고 `Alt+F9`를 누릅니다. 먼저 `scripts/build.sh`로 모듈을 만들어 두어야 합니다.

## 아직 안 되는 것

- Firecracker와 ARM64의 KVM에서는 실행하지 않았습니다.
- 모듈은 리눅스에서만 빌드합니다. 다른 컴퓨터에서는 만든 파일을 `build`의 같은 자리에 복사합니다.
- `Misihi.Machine`은 유닉스 소켓을 써서 윈도우즈에서 컴파일되지 않습니다.
- 앱이 갑자기 꺼지면 기다리던 VM도 스스로 꺼집니다. 다만 그때 끝나지 않는 함수를 돌던 VM은 남고, 임시 폴더의 `misihi-*`도 남습니다.

## 라이선스

[MIT](LICENSE)
