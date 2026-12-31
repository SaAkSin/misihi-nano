{ Runs modules from the terminal. See README.md. }
program MisihiNano;

{$APPTYPE CONSOLE}

uses
  {$ifdef UNIX}cthreads,{$endif}
  SysUtils,
  Misihi.Image in 'host/Misihi.Image.pas',
  Misihi.Machine in 'host/Misihi.Machine.pas',
  Misihi.Callbacks in 'host/Misihi.Callbacks.pas',
  Misihi.Settings in 'host/Misihi.Settings.pas',
  Misihi.Pool in 'host/Misihi.Pool.pas',
  Misihi.Tls in 'host/Misihi.Tls.pas',
  Misihi.Remote in 'host/Misihi.Remote.pas',
  Misihi.Modules in 'host/Misihi.Modules.pas',
  Misihi.Data in 'shared/Misihi.Data.pas',
  Misihi.Stubs in 'tools/Misihi.Stubs.pas';

procedure Usage;
begin
  WriteLn('MisihiNano call <module> <function> [<file with the data> [<file for the answer>]]');
  WriteLn('MisihiNano thumbnail <module> <picture> <new JPEG file> [<longest side>]');
  WriteLn('MisihiNano bench <module> [<picture>]');
  WriteLn('MisihiNano check <folder of a module> [<settings as JSON>]');
  WriteLn('MisihiNano ask <folder with modules.json> <module> <function> [<file with the data> [<file for the answer>]]');
  WriteLn('MisihiNano stub <declaration, such as PictureApi.pas>');
  WriteLn('MisihiNano image <ELF file for ARM64> <module>');
  WriteLn('MISIHI_ACCELERATOR=hvf uses the hypervisor of a Mac for modules of its processor.');
  Halt(2);
end;

function StartMachine(const Module: string; Memory: Integer): TMachine;
var
  Accelerator: string;
begin
  Accelerator := '';
  if CpuOf(LoadBytes(Module)) = HostCpu then
    Accelerator := GetEnvironmentVariable('MISIHI_ACCELERATOR');
  Result := TMachine.Create(Module, Memory, Accelerator);
end;

{ How long it takes until the first answer, for a call, and for a thumbnail }
procedure Bench(const Module, Picture: string);
const
  Starts = 20;
  Calls = 2000;
var
  Machine: TMachine;
  Times: array[1..Starts] of Double;
  Data: RawByteString;
  Before: Int64;
  Value: Double;
  I, J: Integer;

  function Now_: Int64;
  begin
    Result := GetTickCount64;
  end;

begin
  for I := 1 to Starts do
  begin
    Before := Now_;
    Machine := StartMachine(Module, 128);
    try
      Machine.Call('echo');
      Value := Now_ - Before;
    finally
      Machine.Free;
    end;
    { Sorted }
    J := I;
    while (J > 1) and (Times[J - 1] > Value) do
    begin
      Times[J] := Times[J - 1];
      Dec(J);
    end;
    Times[J] := Value;
  end;
  WriteLn(Format('first answer: median %.0f ms, %.0f to %.0f', [Times[Starts div 2],
    Times[1], Times[Starts]]));
  Machine := StartMachine(Module, 256);
  try
    Machine.Call('echo');
    Before := Now_;
    for I := 1 to Calls do
      Machine.Call('echo', 'hello');
    WriteLn(Format('a call: %.3f ms', [(Now_ - Before) / Calls]));
    if Picture <> '' then
    begin
      Data := #$40#$01 + LoadBytes(Picture);
      Before := Now_;
      Machine.Call('thumbnail', Data, 60000);
      WriteLn(Format('thumbnail: %d ms', [Now_ - Before]));
    end;
  finally
    Machine.Free;
  end;
end;

{ Large pictures need memory: 8 bytes for each of their points. }
function CallModule(const Module, Name: string; const Data: RawByteString): RawByteString;
var
  Machine: TMachine;
begin
  Machine := StartMachine(Module, 256);
  try
    Result := Machine.Call(Name, Data, 60000);
  finally
    Machine.Free;
  end;
end;

{ Stands for the callbacks, which only the application has }
function NoCallback(const Data: RawByteString): RawByteString;
begin
  raise ECallback.Create('MisihiNano has no callbacks.');
end;

{ Starts the module like an application does. For a look before it is used }
procedure Check(const Folder, Changes: string);
var
  Pool: TModulePool;
  Settings: TModuleSettings;
  Name: string;
begin
  Settings := LoadModule(Folder, Changes);
  for Name in Settings.Callbacks do
    if not HasCallback(Name) then
      RegisterCallback(Name, NoCallback);
  Pool := TModulePool.Create(Folder, Changes);
  try
    WriteLn(Format('%s %s (%s) works.', [Settings.Name, Settings.Version, CpuNames[Settings.Cpu]]));
    WriteLn(Format('memory %d MB, timeout %d ms, warm %d, max %d, calls %d', [Settings.Memory,
      Settings.Timeout, Settings.Warm, Settings.Max, Settings.Calls]));
    if Length(Settings.Callbacks) > 0 then
      WriteLn('The program that runs it has to register the callbacks ' + string.Join(', ', Settings.Callbacks) + '.');
  finally
    Pool.Free;
  end;
end;

{ Like an application, whether the module is here or on another computer }
function Ask(const Folder, Module, Name: string; const Data: RawByteString): RawByteString;
var
  Modules: TDeployedModules;
begin
  Modules := TDeployedModules.Create(Folder);
  try
    Result := Modules.Call(Module, Name, Data);
  finally
    Modules.Free;
  end;
end;

var
  Data, Answer: RawByteString;
  Side, Next: Integer;
begin
  try
    if (ParamStr(1) = 'image') and (ParamCount = 3) then
      SaveBytes(ParamStr(3), Arm64Image(LoadBytes(ParamStr(2))))
    else if (ParamStr(1) = 'stub') and (ParamCount = 2) then
      UpdateStubs(ParamStr(2))
    else if (ParamStr(1) = 'bench') and (ParamCount in [2, 3]) then
      Bench(ParamStr(2), ParamStr(3))
    else if (ParamStr(1) = 'check') and (ParamCount in [2, 3]) then
      Check(ParamStr(2), ParamStr(3))
    else if (ParamStr(1) = 'thumbnail') and (ParamCount in [4, 5]) then
    begin
      Side := StrToIntDef(ParamStr(5), 320);
      if (Side < 1) or (Side > 4096) then
        raise Exception.Create('The longest side is 1 to 4096.');
      Data := AnsiChar(Side and $FF) + AnsiChar(Side shr 8) + LoadBytes(ParamStr(3));
      SaveBytes(ParamStr(4), CallModule(ParamStr(2), 'thumbnail', Data));
    end
    else if (ParamStr(1) = 'call') and (ParamCount in [3..5]) or
      (ParamStr(1) = 'ask') and (ParamCount in [4..6]) then
    begin
      Next := 4;
      if ParamStr(1) = 'ask' then
        Next := 5;
      Data := '';
      if ParamCount >= Next then
        Data := LoadBytes(ParamStr(Next));
      if ParamStr(1) = 'ask' then
        Answer := Ask(ParamStr(2), ParamStr(3), ParamStr(4), Data)
      else
        Answer := CallModule(ParamStr(2), ParamStr(3), Data);
      if ParamCount > Next then
        SaveBytes(ParamStr(Next + 1), Answer)
      else
        WriteLn(Answer);
    end
    else
      Usage;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
