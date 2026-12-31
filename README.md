# misihi-nano

아직 시제품입니다.

Pascal 모듈 하나를 운영체제 없이 VM으로 부팅합니다. [Toro](https://github.com/torokernel/torokernel)의 생각을 따르지만, 그 코드는 보지 않고 규격만 보고 썼습니다.

- `src/`: 커널(`Misihi.Kernel`)과 모듈이 쓰는 유닛(`Misihi.Module`)
- `modules/Picture.dpr`: 썸네일 모듈
- `host/`, `tests/`: 시험용 파이썬. 실제 실행기는 Pascal로 만들 예정입니다.

```sh
./build.sh            # x86-64. Free Pascal 3.2.4, binutils
./build.sh aarch64    # Free Pascal 3.2.4의 aarch64-linux 교차 컴파일러가 /opt/fpc-a64에 필요
python3 tests/run.py x86_64 그림.png 그림.jpg
```

리눅스에서 QEMU 8.2.2의 에뮬레이션으로만 시험했습니다. KVM, macOS, 윈도우즈에서는 실행하지 않았습니다.

프로젝트의 이름은 misihi-nano이고, 코드의 유닛은 `Misihi.`로 시작합니다. Pascal의 이름에는 `-`를 쓸 수 없습니다.

## 라이선스

[MIT](LICENSE)
