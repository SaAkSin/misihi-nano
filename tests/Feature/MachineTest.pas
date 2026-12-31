{ Boots the module Picture on both processors. scripts/build.sh has to make it first. }
unit MachineTest;

interface

uses
  SysUtils, Classes, DateUtils, Process, FPImage, FPReadJPEG, FPWriteJPEG, FPWritePNG, fpjson, jsonparser,
  TestFramework, Misihi.Image, Misihi.Machine;

type
  TMachineTest = class(TTestCase)
  private
    { Both are for the processor of the test that is running. }
    FCpu: TModuleCpu;
    FMachine: TMachine;
    procedure Start(Cpu: TModuleCpu; Memory: Integer = 128);
    { The function has to end the machine, and the kernel says why. }
    procedure CheckEnds(const Name: string);
  protected
    procedure TearDown; override;
  published
    procedure TestStandardLibrary;
    procedure TestClockRunsAtTheRightSpeed;
    procedure TestMachinesOfTheSameSecondDiffer;
    procedure TestLargeMessages;
    procedure TestExceptionsAreAnswers;
    procedure TestThumbnail;
    procedure TestSameEverywhere;
    procedure TestBrokenPicture;
    procedure TestNoMemoryIsAnException;
    procedure TestMemoryStaysTheSame;
    procedure TestWritingToNilEndsTheMachine;
    procedure TestWritingToCodeEndsTheMachine;
    procedure TestStackOverflowEndsTheMachine;
    procedure TestTimeoutEndsTheMachine;
    procedure TestWaitingTakesNoProcessor;
    procedure TestEndsWithTheProgram;
  end;

implementation

type
  TOpenMachine = class(TMachine);

const
  ModuleFiles: array[TModuleCpu] of string =
    ('build/x86_64/Picture', 'build/aarch64/Picture.img');

var
  { MISIHI_CPUS may name only one, for a computer without the other QEMU. }
  Cpus: set of TModuleCpu;

{ The IDE and tests/run.sh start the tests in the directory of the project. }
function ModuleFile(Cpu: TModuleCpu): string;
begin
  Result := ModuleFiles[Cpu];
  if not FileExists(Result) then
    raise Exception.CreateFmt('There is no %s. Run scripts/build.sh %s first.',
      [Result, CpuNames[Cpu]]);
end;

{ Colours that run from side to side }
function Picture(Width, Height: Integer; Writer: TFPCustomImageWriter): RawByteString;
var
  Image: TFPMemoryImage;
  Stream: TStringStream;
  X, Y: Integer;
begin
  Image := TFPMemoryImage.Create(Width, Height);
  Stream := TStringStream.Create('');
  try
    for Y := 0 to Height - 1 do
      for X := 0 to Width - 1 do
        Image.Colors[X, Y] := FPColor(X * 65535 div Width, Y * 65535 div Height, 20000);
    Image.SaveToStream(Stream, Writer);
    Result := Stream.DataString;
  finally
    Stream.Free;
    Image.Free;
    Writer.Free;
  end;
end;

{ 320 for the longest side }
function Request(const Source: RawByteString): RawByteString;
begin
  Result := #$40#$01 + Source;
end;

{ In milliseconds }
function ProcessorTime(ProcessId: Integer): Int64;
var
  Parts: TStringList;
  Text: string;
  I: Integer;
begin
  Result := 0;
  Parts := TStringList.Create;
  try
    {$ifdef LINUX}
    { A file in /proc has no size. }
    Parts.LoadFromFile(Format('/proc/%d/stat', [ProcessId]));
    Text := Parts.Text;
    Parts.Delimiter := ' ';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := Copy(Text, LastDelimiter(')', Text) + 2, MaxInt);
    Result := (StrToInt64(Parts[11]) + StrToInt64(Parts[12])) * 10;
    {$else}
    { ps of a Mac writes minutes:seconds.hundredths. }
    if not RunCommand('/bin/ps', ['-o', 'time=', '-p', IntToStr(ProcessId)], Text) then
      raise Exception.Create('ps does not know the machine.');
    Parts.Delimiter := ':';
    Parts.DelimitedText := StringReplace(Trim(Text), '.', ':', []);
    if Parts.Count < 3 then
      raise Exception.Create('The time of ps cannot be read: ' + Text);
    for I := 0 to Parts.Count - 2 do
      Result := Result * 60 + StrToInt64(Parts[I]);
    Result := Result * 1000 + StrToInt64(Parts[Parts.Count - 1]) * 10;
    {$endif}
  finally
    Parts.Free;
  end;
end;

{ MISIHI_ACCELERATOR is for the modules of the processor of this computer. }
procedure TMachineTest.Start(Cpu: TModuleCpu; Memory: Integer);
var
  Accelerator: string;
begin
  Accelerator := '';
  if Cpu = HostCpu then
    Accelerator := GetEnvironmentVariable('MISIHI_ACCELERATOR');
  FreeAndNil(FMachine);
  FCpu := Cpu;
  FMachine := TMachine.Create(ModuleFile(Cpu), Memory, Accelerator);
end;

procedure TMachineTest.TearDown;
begin
  FreeAndNil(FMachine);
end;

procedure TMachineTest.CheckEnds(const Name: string);
var
  Cpu: TModuleCpu;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    try
      FMachine.Call(Name);
      Fail(CpuNames[Cpu] + ' has answered.');
    except
      on E: EModuleGone do
        CheckTrue(Pos('misihi: fault', E.Message) > 0, CpuNames[Cpu] + ': ' + E.Message);
    end;
    CheckFalse(FMachine.Running, CpuNames[Cpu] + ' still runs.');
  end;
end;

procedure TMachineTest.TestStandardLibrary;
var
  Cpu: TModuleCpu;
  About: TJSONObject;
  Time: TDateTime;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    About := GetJSON(FMachine.Call('about')) as TJSONObject;
    try
      CheckEquals(CpuNames[Cpu], About.Strings['cpu']);
      CheckEquals('misihi,pascal,unikernel', About.Strings['words']);
      CheckEquals(Sqrt(2.0), About.Floats['root'], 1e-12);
      { A machine has the time of UTC. }
      Time := ScanDateTime('yyyy-mm-dd hh:nn:ss', About.Strings['time']);
      CheckTrue(Abs(Time - LocalTimeToUniversal(Now)) < 1 / 24 / 60, About.Strings['time']);
    finally
      About.Free;
    end;
  end;
end;

{ A wrong rate of the counter would be off by a factor. }
procedure TMachineTest.TestClockRunsAtTheRightSpeed;

  function Time: TDateTime;
  var
    About: TJSONObject;
  begin
    About := GetJSON(FMachine.Call('about')) as TJSONObject;
    Result := ScanDateTime('yyyy-mm-dd hh:nn:ss', About.Strings['time']);
    About.Free;
  end;

var
  Cpu: TModuleCpu;
  Before: TDateTime;
  Seconds: Int64;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    Before := Time;
    Sleep(5000);
    Seconds := Round((Time - Before) * SecsPerDay);
    CheckTrue((Seconds >= 4) and (Seconds <= 6), Format('%s: %d s', [CpuNames[Cpu], Seconds]));
  end;
end;

{ Four machines start within two seconds, so some of them have the same time. }
procedure TMachineTest.TestMachinesOfTheSameSecondDiffer;
const
  Files: array[TModuleCpu] of string = ('build/x86_64/Album', 'build/aarch64/Album.img');
var
  Cpu: TModuleCpu;
  Seen, Answer: TStringList;
  I, Line: Integer;
begin
  Seen := TStringList.Create;
  Answer := TStringList.Create;
  try
    for Cpu in Cpus do
      for I := 1 to 4 do
      begin
        FreeAndNil(FMachine);
        FMachine := TMachine.Create(Files[Cpu]);
        Answer.Text := FMachine.Call('chance');
        CheckEquals(3, Answer.Count, Answer.Text);
        { Version 4, as under Linux }
        CheckEquals('4', Answer[0][16], Answer[0]);
        CheckTrue(Answer[0][21] in ['8', '9', 'A', 'B'], Answer[0]);
        CheckEquals(200, Length(Answer[2]));
        for Line := 0 to 2 do
        begin
          CheckEquals(-1, Seen.IndexOf(Answer[Line]), CpuNames[Cpu] + ' again: ' + Answer[Line]);
          Seen.Add(Answer[Line]);
        end;
        Answer.Text := FMachine.Call('chance');
        CheckEquals(-1, Seen.IndexOf(Answer[0]), 'the second GUID');
        CheckEquals(-1, Seen.IndexOf(Answer[2]), 'the second bytes');
      end;
  finally
    Answer.Free;
    Seen.Free;
  end;
end;

procedure TMachineTest.TestLargeMessages;
const
  Sizes: array[0..5] of Integer = (0, 1, 16384, 16385, 400000, 5000000);
var
  Cpu: TModuleCpu;
  Size, I: Integer;
  Data: RawByteString;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    for Size in Sizes do
    begin
      SetLength(Data, Size);
      for I := 1 to Size do
        Data[I] := AnsiChar((I * 7 + I div 251) and $FF);
      CheckTrue(FMachine.Call('echo', Data) = Data, Format('%s, %d bytes', [CpuNames[Cpu], Size]));
    end;
  end;
end;

procedure TMachineTest.TestExceptionsAreAnswers;
var
  Cpu: TModuleCpu;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    try
      FMachine.Call('fail');
      Fail('There was no exception.');
    except
      on E: EModuleFailed do
        CheckEquals('EConvertError: The module says no.', E.Message);
    end;
    try
      FMachine.Call('unknown');
      Fail('There was no exception.');
    except
      on E: EModuleFailed do
        CheckTrue(Pos('no function unknown', E.Message) > 0, E.Message);
    end;
    CheckEquals('yes', FMachine.Call('echo', 'yes'));
  end;
end;

procedure TMachineTest.TestThumbnail;
var
  Cpu: TModuleCpu;
  Image: TFPMemoryImage;
  Reader: TFPReaderJPEG;
  Stream: TStringStream;
  Source: RawByteString;
begin
  Source := Request(Picture(800, 500, TFPWriterJPEG.Create));
  for Cpu in Cpus do
  begin
    Start(Cpu);
    Stream := TStringStream.Create(FMachine.Call('thumbnail', Source, 30000));
    Image := TFPMemoryImage.Create(0, 0);
    Reader := TFPReaderJPEG.Create;
    try
      Image.LoadFromStream(Stream, Reader);
      CheckEquals(320, Image.Width);
      CheckEquals(200, Image.Height);
      { Red grows to the right, green downwards. }
      CheckTrue(Image.Colors[300, 100].Red > Image.Colors[20, 100].Red + 40000, 'red');
      CheckTrue(Image.Colors[160, 190].Green > Image.Colors[160, 10].Green + 40000, 'green');
    finally
      Reader.Free;
      Image.Free;
      Stream.Free;
    end;
  end;
end;

{ Both processors make the same file, and so does a process where modules can be one. }
procedure TMachineTest.TestSameEverywhere;
var
  Cpu: TModuleCpu;
  {$if defined(LINUX) and defined(CPUX86_64)}
  Other: TModuleProcess;
  {$endif}
  Kind: Integer;
  Source, Expected: RawByteString;
begin
  for Kind := 0 to 1 do
  begin
    if Kind = 0 then
      Source := Request(Picture(500, 700, TFPWriterPNG.Create))
    else
      Source := Request(Picture(700, 500, TFPWriterJPEG.Create));
    Expected := '';
    {$if defined(LINUX) and defined(CPUX86_64)}
    Other := TModuleProcess.Create(ModuleFile(mcX64));
    try
      Expected := Other.Call('thumbnail', Source);
    finally
      Other.Free;
    end;
    {$endif}
    for Cpu in Cpus do
    begin
      Start(Cpu);
      if Expected = '' then
        Expected := FMachine.Call('thumbnail', Source, 30000)
      else
        CheckTrue(FMachine.Call('thumbnail', Source, 30000) = Expected, CpuNames[Cpu]);
    end;
  end;
end;

procedure TMachineTest.TestBrokenPicture;
var
  Cpu: TModuleCpu;
  Source: RawByteString;
begin
  Source := Picture(400, 300, TFPWriterPNG.Create);
  for Cpu in Cpus do
  begin
    Start(Cpu);
    try
      FMachine.Call('thumbnail', Request(Copy(Source, 1, Length(Source) div 2)));
      Fail('There was no exception.');
    except
      on E: EModuleFailed do ;
    end;
    CheckEquals('yes', FMachine.Call('echo', 'yes'));
  end;
end;

{ 4000 x 3000 points need 96 MB in one piece. }
procedure TMachineTest.TestNoMemoryIsAnException;
var
  Cpu: TModuleCpu;
  Source: RawByteString;
begin
  Source := Request(Picture(4000, 3000, TFPWriterJPEG.Create));
  for Cpu in Cpus do
  begin
    Start(Cpu, 64);
    try
      FMachine.Call('thumbnail', Source, 30000);
      Fail('There was no exception.');
    except
      on E: EModuleFailed do
        CheckTrue(Pos('EOutOfMemory', E.Message) = 1, E.Message);
    end;
    CheckEquals('yes', FMachine.Call('echo', 'yes'));
  end;
end;

procedure TMachineTest.TestMemoryStaysTheSame;

  function Heap: Int64;
  var
    About: TJSONObject;
  begin
    About := GetJSON(FMachine.Call('about')) as TJSONObject;
    Result := About.Int64s['heap'];
    About.Free;
  end;

var
  Cpu: TModuleCpu;
  I: Integer;
  Before: Int64;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    Heap;
    Before := Heap;
    for I := 1 to 500 do
      FMachine.Call('echo', 'again');
    CheckEquals(Before, Heap, CpuNames[Cpu]);
  end;
end;

procedure TMachineTest.TestWritingToNilEndsTheMachine;
begin
  CheckEnds('nil');
end;

procedure TMachineTest.TestWritingToCodeEndsTheMachine;
begin
  CheckEnds('code');
end;

procedure TMachineTest.TestStackOverflowEndsTheMachine;
begin
  CheckEnds('overflow');
end;

procedure TMachineTest.TestTimeoutEndsTheMachine;
var
  Cpu: TModuleCpu;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    { It has booted. }
    FMachine.Call('echo');
    try
      FMachine.Call('hang', '', 300);
      Fail('There was an answer.');
    except
      on E: EModuleTimeout do ;
    end;
    CheckFalse(FMachine.Running, CpuNames[Cpu]);
    try
      FMachine.Call('echo');
      Fail('It has answered.');
    except
      on E: EModuleGone do ;
    end;
  end;
end;

procedure TMachineTest.TestWaitingTakesNoProcessor;
var
  Cpu: TModuleCpu;
  Before, Time: Int64;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    FMachine.Call('echo');
    Before := ProcessorTime(FMachine.ProcessId);
    Sleep(1000);
    Time := ProcessorTime(FMachine.ProcessId) - Before;
    CheckTrue(Time <= 50, Format('%s: %d ms', [CpuNames[Cpu], Time]));
  end;
end;

{ Otherwise machines would stay after a crash of the program that started them. }
procedure TMachineTest.TestEndsWithTheProgram;
var
  Cpu: TModuleCpu;
  Limit: QWord;
begin
  for Cpu in Cpus do
  begin
    Start(Cpu);
    FMachine.Call('echo');
    Sleep(100);
    CheckTrue(FMachine.Running, CpuNames[Cpu]);
    TOpenMachine(FMachine).CloseChannel;
    Limit := GetTickCount64 + 3000;
    while FMachine.Running and (GetTickCount64 < Limit) do
      Sleep(5);
    CheckFalse(FMachine.Running, CpuNames[Cpu] + ' still runs.');
  end;
end;

procedure ReadCpus;
var
  Cpu: TModuleCpu;
  Names: string;
begin
  Names := GetEnvironmentVariable('MISIHI_CPUS');
  for Cpu := Low(TModuleCpu) to High(TModuleCpu) do
    if (Names = '') or (Pos(CpuNames[Cpu], Names) > 0) then
      Include(Cpus, Cpu);
end;

initialization
  ReadCpus;
  RegisterTest(TMachineTest.Suite);
end.
