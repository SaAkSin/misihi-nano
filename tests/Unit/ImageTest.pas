unit ImageTest;

interface

uses
  SysUtils, TestFramework, Misihi.Image;

type
  TImageTest = class(TTestCase)
  private
    function Elf(Machine: Integer; WithKernel: Boolean): RawByteString;
    procedure CheckRefused(const Bytes: RawByteString; const Part: string);
  published
    procedure TestCpuOfModules;
    procedure TestKernelOfModules;
    procedure TestImageHeader;
    procedure TestSegmentsKeepTheirPlace;
    procedure TestRefusesOtherFiles;
    procedure TestRefusesCutOffFiles;
  end;

implementation

function LE(Value: Int64; Size: Integer): RawByteString;
begin
  Result := '';
  while Size > 0 do
  begin
    Result := Result + AnsiChar(Value and $FF);
    Value := Value shr 8;
    Dec(Size);
  end;
end;

{ A small file with two segments. The second one has 16 bytes, and 48 in memory. }
function TImageTest.Elf(Machine: Integer; WithKernel: Boolean): RawByteString;

  function Segment(Offset, Address, FileSize, MemSize: Int64): RawByteString;
  begin
    Result := LE(1, 4) + LE(5, 4) + LE(Offset, 8) + LE($400000 + Address, 8) +
      LE($400000 + Address, 8) + LE(FileSize, 8) + LE(MemSize, 8) + LE(4096, 8);
  end;

begin
  Result := #$7F'ELF'#2#1#1 + StringOfChar(#0, 9) + LE(2, 2) + LE(Machine, 2) + LE(1, 4) +
    LE($400000, 8) + LE(64, 8) + LE(0, 8) + LE(0, 4) + LE(64, 2) + LE(56, 2) + LE(2, 2) + LE(0, 6);
  Result := Result + Segment(0, 0, 256, 256) + Segment(256, 4096, 16, 48);
  if WithKernel then
    Result := Result + LE(7, 4) + LE(8, 4) + LE(1, 4) + 'misihi'#0#0 + LE($400000 + 240, 8);
  Result := Result + StringOfChar(#0, 256 - Length(Result)) + 'the second part.';
end;

procedure TImageTest.CheckRefused(const Bytes: RawByteString; const Part: string);
begin
  try
    Arm64Image(Bytes);
  except
    on E: EImageError do
    begin
      CheckTrue(Pos(Part, E.Message) > 0, E.Message);
      Exit;
    end;
  end;
  Fail('It was taken.');
end;

procedure TImageTest.TestKernelOfModules;
begin
  CheckEquals(1, KernelOf('a module from before the number'));
  CheckEquals(12, KernelOf('..'#0'misihi.kernel=12'#0'3'));
end;

procedure TImageTest.TestCpuOfModules;
begin
  CheckTrue(CpuOf(Elf(62, True)) = mcX64);
  CheckTrue(CpuOf(Arm64Image(Elf(183, True))) = mcArm64);
end;

procedure TImageTest.TestImageHeader;
var
  Image: RawByteString;
begin
  Image := Arm64Image(Elf(183, True));
  { A branch over 240 bytes }
  CheckTrue(Copy(Image, 1, 4) = LE($14000000 + 60, 4), 'entry');
  CheckTrue(Copy(Image, 9, 8) = LE($200000, 8), 'place in memory');
  CheckTrue(Copy(Image, 17, 8) = LE(4096 + 48, 8), 'size in memory');
  CheckTrue(Copy(Image, 33, 8) = LE(2, 8), 'number of program headers');
end;

procedure TImageTest.TestSegmentsKeepTheirPlace;
var
  Image: RawByteString;
begin
  Image := Arm64Image(Elf(183, True));
  CheckEquals(4096 + 16, Length(Image));
  CheckTrue(Copy(Image, 65, 112) = Copy(Elf(183, True), 65, 112), 'program headers');
  CheckEquals('the second part.', Copy(Image, 4097, 16));
end;

procedure TImageTest.TestRefusesOtherFiles;
begin
  CheckRefused('a text', 'not an ELF file');
  CheckRefused(Elf(62, True), 'not an ELF file');
  CheckRefused(Elf(183, False), 'kernel is not in');
  StartExpectingException(EImageError);
  CpuOf('a text');
end;

procedure TImageTest.TestRefusesCutOffFiles;
begin
  CheckRefused(Copy(Elf(183, True), 1, 100), 'cut off');
  CheckRefused(Copy(Elf(183, True), 1, 260), 'cannot be loaded');
end;

initialization
  RegisterTest(TImageTest.Suite);
end.
