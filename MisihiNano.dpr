{ Runs modules from the terminal. See README.md. }
program MisihiNano;

{$APPTYPE CONSOLE}

uses
  SysUtils,
  Misihi.Image in 'host/Misihi.Image.pas',
  Misihi.Machine in 'host/Misihi.Machine.pas';

procedure Usage;
begin
  WriteLn('MisihiNano call <module> <function> [<file with the data> [<file for the answer>]]');
  WriteLn('MisihiNano thumbnail <module> <picture> <new JPEG file> [<longest side>]');
  WriteLn('MisihiNano image <ELF file for ARM64> <module>');
  Halt(2);
end;

{ Large pictures need memory: 8 bytes for each of their points. }
function CallModule(const Module, Name: string; const Data: RawByteString): RawByteString;
var
  Machine: TMachine;
begin
  Machine := TMachine.Create(Module, 256);
  try
    Result := Machine.Call(Name, Data, 60000);
  finally
    Machine.Free;
  end;
end;

var
  Data, Answer: RawByteString;
  Side: Integer;
begin
  try
    if (ParamStr(1) = 'image') and (ParamCount = 3) then
      SaveBytes(ParamStr(3), Arm64Image(LoadBytes(ParamStr(2))))
    else if (ParamStr(1) = 'thumbnail') and (ParamCount in [4, 5]) then
    begin
      Side := StrToIntDef(ParamStr(5), 320);
      if (Side < 1) or (Side > 4096) then
        raise Exception.Create('The longest side is 1 to 4096.');
      Data := AnsiChar(Side and $FF) + AnsiChar(Side shr 8) + LoadBytes(ParamStr(3));
      SaveBytes(ParamStr(4), CallModule(ParamStr(2), 'thumbnail', Data));
    end
    else if (ParamStr(1) = 'call') and (ParamCount in [3..5]) then
    begin
      Data := '';
      if ParamCount > 3 then
        Data := LoadBytes(ParamStr(4));
      Answer := CallModule(ParamStr(2), ParamStr(3), Data);
      if ParamCount > 4 then
        SaveBytes(ParamStr(5), Answer)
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
