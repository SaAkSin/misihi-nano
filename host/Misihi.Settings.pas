{ The folder of a module: module.json, and a file for each processor.

  module.json says what the module is, and how it runs when nobody says otherwise. The
  place that runs it may change how it runs, with an object of the same keys. README.md
  lists them. }
unit Misihi.Settings;

interface

uses
  SysUtils, Classes, Misihi.Image, Misihi.Machine;

type
  EModuleSettings = class(EModule);

  TModuleSettings = record
    Name, Version: string;
    { For the processor of this computer, or for the other one if there is no such file }
    FileName: string;
    Cpu: TModuleCpu;
    { What the pool may call }
    Functions: TArray<string>;
    { The functions of the program that the module may call. See Misihi.Callbacks }
    Callbacks: TArray<string>;
    { Every machine has to answer this function before it is used. May be empty }
    Check: string;
    { MB for a machine }
    Memory: Integer;
    { Milliseconds for a call, with the time it waits for a machine }
    Timeout: Integer;
    { Machines that are kept ready }
    Warm: Integer;
    { Machines at the same time, never fewer than Warm }
    Max: Integer;
    { A machine is replaced after so many calls. 0: never }
    Calls: Integer;
    { See TMachine }
    Accelerator: string;
    function Provides(const Func: string): Boolean;
  end;

{ Changes is empty, or the text of a JSON object with memory, timeout, warm, max, calls or
  accelerator. }
function LoadModule(const Folder: string; const Changes: string = ''): TModuleSettings;

implementation

uses
  fpjson, jsonparser;

function ParseObject(const Text, Where: string): TJSONObject;
var
  Data: TJSONData;
begin
  try
    Data := GetJSON(Text);
  except
    on E: Exception do
      raise EModuleSettings.CreateFmt('%s cannot be read: %s', [Where, E.Message]);
  end;
  if not (Data is TJSONObject) then
  begin
    Data.Free;
    raise EModuleSettings.CreateFmt('%s has to be an object.', [Where]);
  end;
  Result := TJSONObject(Data);
end;

function TextOf(Data: TJSONData; const Key, Where: string): string;
begin
  if Data.JSONType <> jtString then
    raise EModuleSettings.CreateFmt('%s: %s has to be a text.', [Where, Key]);
  Result := Data.AsString;
end;

procedure Number(Data: TJSONData; const Key, Where: string; Least, Most: Integer;
  var Value: Integer);
begin
  if not (Data is TJSONIntegerNumber) or (Data.AsInteger < Least) or (Data.AsInteger > Most) then
    raise EModuleSettings.CreateFmt('%s: %s has to be a number from %d to %d.',
      [Where, Key, Least, Most]);
  Value := Data.AsInteger;
end;

{ How it runs. False for another key }
function ReadLimit(Data: TJSONData; const Key, Where: string;
  var Settings: TModuleSettings): Boolean;
begin
  Result := True;
  if Key = 'memory' then
    Number(Data, Key, Where, 32, 2048, Settings.Memory)
  else if Key = 'timeout' then
    Number(Data, Key, Where, 1, 24 * 60 * 60 * 1000, Settings.Timeout)
  else if Key = 'warm' then
    Number(Data, Key, Where, 0, 1000, Settings.Warm)
  else if Key = 'max' then
    Number(Data, Key, Where, 1, 1000, Settings.Max)
  else if Key = 'calls' then
    Number(Data, Key, Where, 0, MaxInt, Settings.Calls)
  else if Key = 'accelerator' then
  begin
    Settings.Accelerator := TextOf(Data, Key, Where);
    if (Settings.Accelerator <> '') and (Settings.Accelerator <> 'auto') and
      (Settings.Accelerator <> 'hvf') and
      (Settings.Accelerator <> 'kvm') then
      raise EModuleSettings.CreateFmt('%s: accelerator is auto, kvm, hvf or empty.', [Where]);
  end
  else
    Result := False;
end;

function ReadNames(Data: TJSONData; const Key, Where: string): TArray<string>;
var
  I: Integer;
begin
  if Data.JSONType <> jtArray then
    raise EModuleSettings.CreateFmt('%s: %s has to be a list.', [Where, Key]);
  Result := nil;
  SetLength(Result, Data.Count);
  for I := 0 to Data.Count - 1 do
    Result[I] := TextOf(Data.Items[I], Key, Where);
end;

procedure ReadFiles(Data: TJSONData; const Folder, Where: string; var Settings: TModuleSettings);
var
  I: Integer;
  Cpu: TModuleCpu;
  Name: string;
  Found: Boolean;
begin
  if Data.JSONType <> jtObject then
    raise EModuleSettings.CreateFmt('%s: files has to be an object.', [Where]);
  for I := 0 to Data.Count - 1 do
  begin
    Found := False;
    for Cpu := Low(TModuleCpu) to High(TModuleCpu) do
      if TJSONObject(Data).Names[I] = CpuNames[Cpu] then
      begin
        Found := True;
        Name := TextOf(Data.Items[I], 'files', Where);
        { A module may not name files outside of its folder. }
        if (Name = '') or (Name <> ExtractFileName(Name)) or (Name = '..') then
          raise EModuleSettings.CreateFmt('%s: %s is no name of a file.', [Where, Name]);
        if (Settings.FileName = '') or (Cpu = HostCpu) then
        begin
          Settings.FileName := IncludeTrailingPathDelimiter(Folder) + Name;
          Settings.Cpu := Cpu;
        end;
      end;
    if not Found then
      raise EModuleSettings.CreateFmt('%s: there is no processor %s.',
        [Where, TJSONObject(Data).Names[I]]);
  end;
end;

function LoadModule(const Folder, Changes: string): TModuleSettings;
var
  Where, Key: string;
  Json: TJSONObject;
  I: Integer;
begin
  Result := Default(TModuleSettings);
  Result.Memory := 128;
  Result.Timeout := 10000;
  Result.Warm := 1;
  Result.Max := 4;
  Result.Accelerator := 'auto';
  Where := IncludeTrailingPathDelimiter(Folder) + 'module.json';
  if not FileExists(Where) then
    raise EModuleSettings.CreateFmt('There is no %s.', [Where]);
  Json := ParseObject(LoadBytes(Where), Where);
  try
    for I := 0 to Json.Count - 1 do
    begin
      Key := Json.Names[I];
      if Key = 'name' then
        Result.Name := TextOf(Json.Items[I], Key, Where)
      else if Key = 'version' then
        Result.Version := TextOf(Json.Items[I], Key, Where)
      else if Key = 'check' then
        Result.Check := TextOf(Json.Items[I], Key, Where)
      else if Key = 'functions' then
        Result.Functions := ReadNames(Json.Items[I], Key, Where)
      else if Key = 'callbacks' then
        Result.Callbacks := ReadNames(Json.Items[I], Key, Where)
      else if Key = 'files' then
        ReadFiles(Json.Items[I], Folder, Where, Result)
      else if not ReadLimit(Json.Items[I], Key, Where, Result) then
        raise EModuleSettings.CreateFmt('%s: %s is unknown.', [Where, Key]);
    end;
  finally
    Json.Free;
  end;
  if (Result.Name = '') or (Result.Version = '') or (Result.FileName = '') or
    (Length(Result.Functions) = 0) then
    raise EModuleSettings.CreateFmt('%s needs name, version, files and functions.', [Where]);
  { For tests: only a module of this processor can use it. }
  if (Result.Accelerator = 'auto') and (Result.Cpu = HostCpu) and
    (GetEnvironmentVariable('MISIHI_ACCELERATOR') <> '') then
    Result.Accelerator := GetEnvironmentVariable('MISIHI_ACCELERATOR');

  if Trim(Changes) <> '' then
  begin
    Where := 'The settings of ' + Result.Name;
    Json := ParseObject(Changes, Where);
    try
      for I := 0 to Json.Count - 1 do
        if not ReadLimit(Json.Items[I], Json.Names[I], Where, Result) then
          raise EModuleSettings.CreateFmt('%s: %s cannot be set.', [Where, Json.Names[I]]);
    finally
      Json.Free;
    end;
  end;
  if Result.Max < Result.Warm then
    Result.Max := Result.Warm;
end;

{ TModuleSettings }

function TModuleSettings.Provides(const Func: string): Boolean;
var
  Name: string;
begin
  for Name in Functions do
    if Name = Func then Exit(True);
  Result := False;
end;

end.
