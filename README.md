# misihi-nano

아직 시제품입니다.

Pascal 모듈 하나를 운영체제 없이 작은 VM으로 부팅합니다.

| 폴더 | 내용 |
| --- | --- |
| `src` | VM 안에서 도는 커널(`Misihi.Kernel`, 난수는 `Misihi.ChaCha`)과 모듈이 쓰는 유닛(`Misihi.Module`) |
| `modules` | 모듈. `Picture`는 사진의 썸네일을 만들고, `Upload`는 올라온 파일을 검사합니다. |
| `host` | 앱이 쓰는 유닛. `Misihi.Pool`은 모듈을 미리 띄워 두고 새 버전으로 핫스왑합니다. `Misihi.Machine`은 VM 하나를 다룹니다. `Misihi.Modules`는 앱과 함께 배포한 모듈이나 다른 컴퓨터의 모듈을 이름으로 부릅니다. `Misihi.Callbacks`에는 모듈이 부를 수 있는 앱의 함수를 등록합니다. `MisihiServe.dpr`은 다른 컴퓨터의 앱이 모듈을 부르게 하는 서버 프로그램입니다. |
| `MisihiNano.dpr` | 터미널에서 모듈을 부르는 프로그램. 아띠 스튜디오로 여는 프로젝트입니다. |
| `shared` | 앱과 모듈이 함께 쓰는 유닛. `Misihi.Data`는 함수의 값을 데이터로 옮깁니다. |
| `tools` | `Misihi.Stubs`는 [선언](#함수-선언과-stub)에서 앱과 모듈의 유닛을 만듭니다. |
| `examples` | `Report`는 [콜백](#모듈에서-앱의-함수-부르기콜백)으로 DB를 조회하는 모듈과 그 앱, 서버입니다. |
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

## 올라온 파일을 검사하는 모듈

`Upload`는 파일의 이름을 믿지 않고 내용을 봅니다. 손상된 파일이나 공격용 파일을 여는 일은 VM 안에서만 일어납니다. 웹 서버 [Paravel](https://github.com/SaAkSin/Paravel)의 `Paravel.Uploads`가 이 모듈을 부르고, 통과한 파일만 저장합니다.

함수 `check`는 파일을 받지 않고, 부른 쪽에 있는 파일에서 필요한 곳만 읽습니다. 그래서 파일이 VM의 메모리보다 커도 됩니다. 데이터로는 설정을 JSON으로 보내고, 모두 빼도 됩니다.

```pascal
Answer := CallModule('upload', 'check', '{"name": "명단.xlsx", "allow": "default,svg", "block": "zip"}',
  ShowProgress, ReadPart, FileSize);
```

```json
{"ok": true, "type": "image/png", "extension": "png", "width": 301, "height": 203}
```

```json
{"ok": false, "reason": "too_large", "detail": "The file unpacks to more than 256 MB.", "type": "application/zip", "extension": "zip"}
```

| 설정 | 뜻 | 정하지 않으면 |
| --- | --- | --- |
| `name` | 파일의 이름. 글 파일의 종류를 정할 때만 봅니다. | 빈 이름 |
| `allow` | 허용할 확장자나 묶음. 쉼표로 잇고, `*`는 모두입니다. | `default` |
| `block` | 차단할 확장자나 묶음. `allow`보다 먼저입니다. | 없음 |
| `pixels` | 사진의 최대 화소(백만) | 100 |

| 형식 | 묶음 | 보는 것 |
| --- | --- | --- |
| png, gif, bmp | `default`, `images` | 구조와 화소. PNG는 끝까지 풀어 봅니다. |
| jpg, webp | `default`, `images` | 구조와 크기. 화소는 풀지 않습니다. |
| pdf | `default`, `documents` | 구조, 암호, 자바스크립트와 자동 실행 |
| xlsx, docx, pptx, hwpx | `default`, `documents` | 모든 항목을 풀어 크기와 CRC, 경로, 매크로를 봅니다. |
| zip | `default`, `archives` | 위와 같음. 4GB가 넘는 ZIP64도 봅니다. |
| txt, log, md, csv, tsv, json | `default`, `text` | UTF-8이나 CP949의 글인지 |
| odt, ods, odp, epub | `documents` | ZIP과 같음 |
| hwp, doc, xls, ppt | `documents` | 안의 목록으로 형식과 매크로를 봅니다. HWP는 암호도 봅니다. |
| svg | 없음 | 스크립트가 있거나 다른 곳에서 가져오면 거절합니다. |
| xlsm, docm, pptm | `macros` | 매크로를 뺀 나머지는 xlsx 등과 같음 |
| mp4, mov, m4a, heic, avif | `video`, `audio`, `images` | 형식과 바깥 틀 |
| webm, mkv, avi, mp3, wav, ogg, flac, tiff, ico, 7z, rar, gz, tar | `video`, `audio`, `images`, `archives` | 앞부분의 형식만 |
| exe, elf, macho, wasm, class | `programs` | 앞부분의 형식만 |
| bin | 없음 | 모르는 형식. `allow`에 `bin`이나 `*`가 있을 때만 |

| `reason` | 뜻 |
| --- | --- |
| `empty` | 빈 파일 |
| `not_allowed` | 설정에서 허용하지 않은 형식 |
| `unsupported` | 모르는 형식 |
| `broken` | 손상됨 |
| `hidden_data` | 파일의 끝이나 사이에 다른 데이터가 있음 |
| `too_large` | 화소가 너무 많거나, 압축을 풀면 256MB와 파일의 열 배를 모두 넘거나, 항목이 너무 많음 |
| `encrypted` | 암호가 걸림 |
| `active_content` | 매크로, 스크립트, 첨부 파일, 다른 컴퓨터에서 가져오는 서식이 있음 |
| `bad_name` | 압축 파일 안의 이름이 폴더 밖이나 링크를 가리키거나 두 번 나옴 |
| `settings` | 파일이 아니라 설정이 틀림. 없는 확장자를 적은 것도 여기에 듭니다. |

- 이름과 내용이 다른 것은 거절하지 않고, `type`과 `extension`에 실제 형식을 답합니다.
- 바이러스 검사기는 아닙니다. 형식에 맞게 만든 악성 파일은 통과할 수 있습니다.
- 보통 PDF도 실행 명령과 똑같은 글자(`/Launch` 등)가 압축되지 않은 채 있으면 거절할 수 있습니다.
- 한 파일을 본 VM은 다시 쓰지 않습니다(`calls`가 1). 앞 사람의 파일이 남아 다음 사람에게 보이는 일이 없습니다.
- 함수 `inspect`는 작은 파일을 데이터로 함께 보냅니다. 이름의 길이(2바이트, 리틀 엔디언), 이름, 파일의 순서이고 설정은 기본값입니다. 63MB까지입니다.

이 모듈은 배열의 범위와 정수의 넘침을 실행 중에 검사합니다(`{$R+}{$Q+}`). 잘못된 접근은 다른 메모리를 읽지 않고 예외가 됩니다. 압축을 푸는 Free Pascal의 `paszlib`에는 이 검사가 없어서, 그곳의 오류는 VM이 막습니다. 에뮬레이션에서 잰 값은 이렇습니다.

| 파일 | 검사 없이 | 검사하며 |
| --- | --- | --- |
| CSV 125MB | 5.1초 | 10.8초 |
| PDF 31MB(객체 4만 개) | 7.1초 | 11.6초 |
| PNG 129MB(9000×9000) | 10.1초 | 10.8초 |
| ZIP 7.6MB(풀면 125MB) | 1.7초 | 1.8초 |
| JPEG 24MB | 0.6초 | 1.6초 |

## 큰 데이터를 나누어 읽기

호출의 데이터는 64MB까지입니다. 더 큰 것은 데이터로 보내지 않고, 모듈이 부른 쪽에서 읽어 가게 합니다. 모듈에서는 순서와 상관없이 필요한 곳을 읽습니다.

```pascal
if SourceSize > 0 then
  ReadSource(SourceSize - 22, Tail, 22);
```

부르는 쪽은 조각을 주는 메서드와 전체 크기를 넘깁니다. 한 번에 1MB까지 물어보고, 물은 만큼 모두 주어야 합니다. 부른 스레드에서 실행됩니다. 다른 컴퓨터의 모듈도 같습니다.

```pascal
function TReader.ReadPart(Offset: Int64; Count: Integer): RawByteString;
```

`timeout`은 모듈이 1MB를 읽을 때마다 다시 셉니다. 전체의 두 배를 읽은 뒤에는 더 늘리지 않으므로, 모듈이 끝없이 읽을 수는 없습니다.

## 함수 선언과 stub

모듈의 함수를 Pascal의 인터페이스로 선언하면, 앱은 데이터를 직접 묶지 않고 함수처럼 부릅니다. 폴더의 이름이 `Picture`이면 선언은 `PictureApi.pas`에 적습니다.

```pascal
unit PictureApi;

interface

uses
  SysUtils;

type
  IPicture = interface
    function Thumbnail(const Photo: TBytes; Size: Integer = 200): TBytes;
  end;

implementation

end.
```

`build/MisihiNano stub modules/Picture/PictureApi.pas`가 유닛 두 개를 만들고 `module.json`의 `functions`에 `IPicture.Thumbnail`을 적습니다. 아띠 스튜디오는 빌드할 때마다 같은 일을 하고, 터미널에서는 `arti stub`도 됩니다. 만들어진 유닛은 고치지 말고 커밋합니다.

| 유닛 | 쓰는 곳 |
| --- | --- |
| `PictureStub` | 앱. `Picture.Thumbnail(Photo, 120)`으로 부릅니다. 배포한 이름이 `module.json`의 `name`과 다르면 `Picture('thumbs')`처럼 적습니다. |
| `PictureServe` | 모듈. 인터페이스를 구현한 클래스를 `ProvidePicture(TPicture.Create)`로 건네고 `Serve`를 부릅니다. |

- **형식**: 정수, `Boolean`, `AnsiChar`, `Single`, `Double`, `Currency`, `TDateTime`, `string`, `UTF8String`, `RawByteString`, `TBytes`와, 선언에 함께 적은 열거형, 레코드, 동적 배열(`TArray<>`도)을 씁니다. `var`와 `out`도 됩니다. 클래스, 포인터, `Variant`, 다른 유닛의 형식은 쓸 수 없고 줄 번호와 함께 오류가 납니다.
- **글자**: `string`은 바이트 그대로 오갑니다. 앱과 모듈 모두 UTF-8을 씁니다.
- **확인 값**: 선언의 모양에서 계산한 값이 두 유닛에 같이 들어갑니다. 함수나 매개변수의 이름, 순서, 형식이 달라지면 값도 달라집니다. 값이 다른 호출은 함수를 실행하지 않고 `EModuleFailed`로 끝나고, 값이 다른 모듈로는 [핫스왑](#모듈-핫스왑)할 수 없습니다.
- 모듈의 함수가 낸 예외는 앱에서 `EModuleFailed`가 됩니다.
- `Provide`로 이름을 붙인 함수와 함께 쓸 수 있습니다. 선언한 함수는 `check`에 적을 수 없습니다.
- stub으로 부르면 [진행률](#모듈의-진행률)은 받지 못합니다.

## 모듈에서 앱의 함수 부르기(콜백)

모듈은 네트워크도 파일도 쓸 수 없습니다. DB처럼 바깥에 있는 것이 필요하면, 모듈을 띄운 프로그램에 등록된 함수를 일하는 도중에 부릅니다. 모듈이 다른 컴퓨터에서 돌면 그 컴퓨터의 프로그램이 답하고, 처음에 부른 앱으로는 접속하지 않습니다.

```
앱 → 모듈(VM) → 등록된 함수 → DB
```

예제 `examples/Report`는 고객 번호로 주문을 조회합니다. `scripts/build.sh`를 실행한 뒤 `build/example/ReportDemo 17`로 돌려 볼 수 있습니다(SQLite 라이브러리가 필요합니다).

1. 부를 함수를 `OrdersHostApi.pas`에 선언합니다. 이름이 `HostApi`로 끝나면 부르는 쪽과 답하는 쪽이 바뀝니다.

   ```pascal
   IOrders = interface
     function Find(CustomerId, Count: Integer): TOrders;
   end;
   ```

2. `build/MisihiNano stub`이 모듈의 `OrdersHostStub`과 앱의 `OrdersHostServe`를 만들고, `module.json`의 `callbacks`에 `IOrders.Find`를 적습니다.
3. 모듈에서는 함수처럼 부릅니다.

   ```pascal
   for Order in Orders.Find(CustomerId, 1000) do
   ```

4. 앱에서는 모듈을 처음 부르기 전에 구현을 등록합니다.

   ```pascal
   ProvideOrders(TOrdersDb.Create('orders.sqlite'));
   LimitCallback('IOrders.Find', 2000);          // 2초까지
   AddCallbackInterceptor(TCallbackLog.Create);  // 부를 때마다 한 줄씩 남깁니다
   ```

선언 없이 바이트로 주고받으려면 앱에서 `RegisterCallback('orders.find', FindOrders)`, 모듈에서 `HostCall('orders.find', Data)`를 씁니다.

**콜백은 VM 밖에서 돕니다.** 모듈이 이상한 값을 보낼 수 있으므로 함수마다 값을 검사하세요. SQL이나 파일 경로를 그대로 받는 함수는 등록하지 마세요. 예제의 모듈은 고객 번호와 개수만 보내고, SQL은 앱에만 있습니다.

모든 콜백은 `TCallbackSession.Run` 한 곳을 지납니다.

- **권한**: 모듈은 `module.json`의 `callbacks`에 있는 것만 부릅니다. 거기에 적힌 것이 앱에 등록되지 않았거나 선언이 서로 다르면 모듈을 띄우지 않습니다. 핫스왑이면 쓰던 모듈이 계속 일합니다.
- **시간**: 한 번에 5초까지이고, 부른 함수에 남은 시간보다 길 수 없습니다. 넘으면 모듈에 오류로 답합니다. 콜백에 쓴 시간도 모듈의 `timeout`에 들어갑니다. 돌고 있는 콜백을 강제로 멈출 수는 없으므로, DB 조회에도 시간 제한을 거세요. 남은 시간은 `CurrentCallback.Left`입니다.
- **동시에**: 콜백마다 16개까지 돕니다. 시간을 넘겨 아직 끝나지 않은 것도 셉니다. 더 부르면 바쁘다고 답합니다. 시간과 개수는 `LimitCallback`으로 바꿉니다.
- **크기**: 보내는 데이터는 1MB, 답은 16MB까지입니다.
- **오류**: `ECallback`의 메시지만 모듈에 전합니다. 다른 예외에는 서버 이름이나 데이터가 들어 있을 수 있어서 실패했다고만 알립니다. 모듈에서는 `EHostCall`이 됩니다.
- **끼워 넣기**: `TCallbackInterceptor`를 이어받아 `Before`에서 거절하거나 `After`에서 기록합니다. `After`는 거절된 것까지 모두 받습니다. `TCallbackLog`는 데이터를 뺀 이름, 시간, 크기, 오류의 원인을 표준 출력에 적습니다.
- **스레드**: 콜백은 매번 새 스레드에서 돌고, 여러 개가 함께 돌 수 있습니다. DB 연결은 부를 때마다 열거나 연결 풀에서 꺼내세요.

콜백 안에서 `CurrentCallback`으로 어느 모듈의 어느 함수가, 어느 앱의 부름으로(`Caller`) 불렀는지 알 수 있습니다. 모듈끼리 서로 부르는 기능은 아직 없어서 `Depth`는 언제나 1입니다.

모듈이 다른 컴퓨터에 있으면 `MisihiServe` 대신 콜백을 등록한 서버 프로그램을 만듭니다. 설정은 `MisihiServe`와 같습니다. 아띠 스튜디오의 배치 다이어그램에서는 misihi의 **Callback Program**에 이 프로그램을 정하면 빌드해서 올려 줍니다.

```pascal
begin
  ProvideOrders(TOrdersDb.Create('orders.sqlite'));
  ServeModules;   // Misihi.Serve
end.
```

POSA의 패턴으로 보면 요청의 번호는 Asynchronous Completion Token이고, 위의 검사와 기록은 Interceptor입니다. 전문은 `src/Misihi.Module.pas`에 있습니다.

## 난수와 GUID

VM을 띄울 때마다 앱이 있는 운영체제의 안전한 난수 32바이트를 모듈에 넘기고, 커널이 그것으로 난수를 만듭니다(ChaCha20). 모듈의 코드는 고칠 것이 없습니다.

| 모듈에서 | 토큰, 키, 비밀번호에 |
| --- | --- |
| `RandomBytes(32)`(`Misihi.Module`) | 씁니다. |
| `CreateGUID` | 추측할 수 없는 122비트입니다. 키에는 `RandomBytes`를 쓰세요. |
| `/dev/urandom`을 읽는 코드 | 씁니다. |
| `Randomize`와 `Random` | **쓰지 마세요.** VM마다 다른 수가 나오지만, 시작값이 32비트뿐이고 나온 수를 보면 다음 수를 계산할 수 있습니다. |

- `Randomize`를 부르지 않은 `Random`은 Delphi처럼 늘 같은 수를 냅니다.
- 이 기능이 생기기 전에 만든 모듈은 같은 초에 띄운 VM끼리 GUID가 같습니다. **모듈을 다시 빌드해야 고쳐집니다.**
- 새 모듈을 옛 앱이나 옛 `MisihiServe`로 띄우면 CPU의 난수를 씁니다. CPU에도 없으면(Apple M1 등) 안전하지 않은 값을 내는 대신, 난수를 처음 찾을 때 VM이 이유를 남기고 꺼집니다.

## 모듈의 진행률

오래 걸리는 함수는 `Report`로 진행률(0부터 100까지)을 알립니다. 늘어날 때만 전합니다.

```pascal
Report(40);
```

부르는 쪽은 마지막 값으로 메서드를 줍니다. 부른 스레드에서 실행되고, 예외를 내면 함수를 멈추고 그 VM을 버립니다. 다른 컴퓨터의 모듈도 같습니다.

```pascal
Answer := CallModule('upload', 'inspect', Data, ShowProgress);   // procedure ShowProgress(Percent: Integer);
```

진행률을 모르는 옛 모듈이나 옛 앱과도 함께 쓸 수 있습니다. 그때는 진행률만 오지 않습니다. 다만 다른 컴퓨터의 모듈에 진행률을 물으려면 그쪽의 `MisihiServe`도 새것이어야 하고, 아니면 호출이 거절됩니다.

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

`callbacks`에는 모듈이 부르는 [앱의 함수](#모듈에서-앱의-함수-부르기콜백)를 적습니다. 없으면 아무것도 부를 수 없습니다.

배포하기 전에 `build/MisihiNano check <폴더> [설정]`으로 모듈이 뜨는지 볼 수 있습니다.

## 배포한 모듈 부르기

아띠 스튜디오의 배치 다이어그램에서 앱과 이은 모듈은 앱과 함께 서버에 올라갑니다. 앱에서는 `Misihi.Modules`로 다이어그램의 이름을 부릅니다. 폴더와 설정은 이 유닛이 찾습니다.

```pascal
Thumbnail := CallModule('picture', 'thumbnail', Data);
```

프로그램 옆의 `misihi/modules.json`을 읽고, 모듈은 처음 부를 때 띄웁니다. 시작할 때 모두 띄우려면 `DeployedModules.Start`를 부릅니다. 다이어그램에서 잇지 않은 모듈을 부르면 `EModule`이 납니다. 다른 폴더를 쓰려면 환경 변수 `MISIHI_MODULES`에 적습니다.

## 다른 컴퓨터의 모듈 부르기

모듈을 앱과 다른 컴퓨터에서 돌릴 수 있습니다. 앱의 코드는 그대로이고 `modules.json`만 다릅니다. 모듈이 있는 컴퓨터에서는 `MisihiServe`가 모듈을 띄워 두고 요청을 받습니다. 아띠 스튜디오의 배치 다이어그램으로 배포하면 아래의 파일과 키를 모두 만들어 줍니다.

모듈이 있는 컴퓨터(x86-64 리눅스)에는 프로그램 옆에 `misihi` 폴더를 두고, 설정을 파일이나 환경 변수 `MISIHI_SERVE`로 줍니다.

```sh
build/MisihiServe key              # 새 키를 만듭니다
build/MisihiServe settings.json    # 모듈을 띄우고 요청을 받습니다
```

```json
{"listen": "0.0.0.0", "port": 7707,
 "clients": {"shop": {"key": "<64자리 키>", "modules": ["picture"]}}}
```

앱마다 이름과 키를 따로 주고, `modules`에는 그 앱이 부를 수 있는 모듈만 적습니다. 다른 모듈을 부르면 거절합니다.

부르는 쪽의 `misihi` 폴더에는 두 파일을 둡니다. `keys.json`은 앱의 계정만 읽을 수 있게 하고 Git에 넣지 않습니다.

```json
{"version": 1, "modules": {"picture": {"server": "192.168.0.10:7707", "timeout": 10000}}}
```

```json
{"192.168.0.10:7707": {"client": "shop", "key": "<64자리 키>"}}
```

앱을 만들기 전에 `build/MisihiNano ask <misihi 폴더> picture about`으로 연결을 볼 수 있습니다.

- **암호화**: TLS 1.3으로 보내고, 인증서 대신 앱의 키로 서로를 확인합니다. 키는 네트워크로 나가지 않습니다. OpenSSL 1.1.1이나 3이 두 쪽에 있어야 합니다. 리눅스에는 대개 있고, Mac에서는 `brew install openssl@3`으로 설치합니다. 다른 파일을 쓰려면 `MISIHI_LIBSSL`에 적습니다.
- **끊겼을 때**: 서버를 다시 켜는 동안에는 8초까지(제한 시간이 더 짧으면 그때까지) 다시 연결해 봅니다. 그 뒤에는 아래의 예외가 납니다. 서버를 `SIGTERM`으로 끄면 하던 호출은 끝까지 하고, 시작하지 않은 호출은 그렇다고 알려 부르는 쪽이 저절로 다시 부릅니다. 실행했을지도 모르는 함수를 저절로 다시 부르지는 않습니다.
- **제한 시간**: 데이터를 주고받는 시간도 들어갑니다. 모듈이 있는 쪽의 `timeout`이 더 짧으면 그것을 따릅니다.
- **크기**: 데이터와 답은 하나에 64MB까지입니다. 작은 데이터를 자주 주고받는 모듈은 네트워크 때문에 느려집니다.
- **전문**: 요청은 길이(4바이트), 버전(1바이트, 1부터 3까지. 2는 진행률도 받겠다는 뜻이고 3은 나누어 읽을 데이터도 있다는 뜻), 남은 시간(4바이트, 밀리초), 모듈 이름과 함수 이름(각각 길이 1바이트와 이름), 버전 3이면 나누어 읽을 데이터의 크기(8바이트), 데이터 순서입니다. 응답은 길이(4바이트), 결과 코드(1바이트), 답이나 오류 메시지입니다. 숫자는 리틀 엔디언입니다. 진행률을 받겠다고 하면 답에 앞서 결과 코드 6과 진행률(1바이트)이 여러 번 올 수 있습니다. 버전 3에서는 결과 코드 8과 위치(8바이트), 크기(4바이트)도 오고, 부른 쪽이 크기(4바이트)와 그 부분을 보냅니다. 결과 코드는 `host/Misihi.Remote.pas`에 있습니다.
- **핫스왑**: 모듈이 있는 컴퓨터의 `misihi`를 바꾸면 부르는 앱은 그대로 새 모듈을 씁니다.

## 모듈 핫스왑

`HotSwap`은 앱을 끄지 않고 모듈을 새 버전으로 바꿉니다. 같은 폴더에 다른 설정만 주어도 됩니다.

1. 새 버전의 VM을 `warm`만큼 띄우고 `functions`와 `check`를 확인합니다. 실패하면 예외가 나고 쓰던 버전이 계속 일합니다.
2. 새 호출과 기다리던 호출을 새 버전으로 보냅니다.
3. 옛 버전의 VM은 하던 호출을 마치면 꺼집니다.

[선언](#함수-선언과-stub)이 조금이라도 다른 모듈은 `EModuleOther`로 거절합니다. 앱의 stub과 맞지 않기 때문입니다. 앱을 새 stub으로 다시 빌드해 함께 배포하세요.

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
| `EModuleOther` | 핫스왑하려는 모듈의 선언이 쓰던 것과 다릅니다. 쓰던 모듈이 계속 일합니다. |
| `EModuleGone` | 메모리 오류 등으로 VM이 꺼졌습니다. 커널이 남긴 이유가 함께 나옵니다. |
| `EModuleTimeout` | 정한 시간(밀리초)을 넘겨 VM을 껐습니다. |
| `EModuleBusy` | 시간 안에 빈 VM이 없었습니다. 함수를 시작하지 않았으므로 다시 불러도 됩니다. 풀에서만 납니다. |
| `EModuleAway` | 다른 컴퓨터에 연결하지 못했거나 키를 받아 주지 않았습니다. 함수를 시작하지 않았으므로 다시 불러도 됩니다. |
| `EModuleLost` | 다른 컴퓨터의 함수를 부르는 중에 연결이 끊겼습니다. 함수가 실행되었을 수 있습니다. |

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

`MISIHI_CPUS=x86_64`를 주면 한 종류의 CPU만 시험합니다. `MISIHI_FUZZ=100000`을 주면 형식마다 그만큼의 망가진 파일을 업로드 검사에 넣어 봅니다. 파일은 할 때마다 다릅니다.

아띠 스튜디오에서는 `MisihiNano.dpr`을 열고 `Alt+F9`를 누릅니다. 먼저 `scripts/build.sh`로 모듈을 만들어 두어야 합니다.

## 아직 안 되는 것

- Firecracker와 ARM64의 KVM에서는 실행하지 않았습니다.
- 모듈은 리눅스에서만 빌드합니다. 다른 컴퓨터에서는 만든 파일을 `build`의 같은 자리에 복사합니다.
- 앱이 끊긴 뒤에도 다른 컴퓨터의 함수는 제 시간 제한까지 돕니다.
- `Misihi.Machine`은 유닉스 소켓을 써서 윈도우즈에서 컴파일되지 않습니다.
- 앱이 갑자기 꺼지면 기다리던 VM도 스스로 꺼집니다. 다만 그때 끝나지 않는 함수를 돌던 VM은 남고, 임시 폴더의 `misihi-*`도 남습니다.

## 라이선스

[MIT](LICENSE)
