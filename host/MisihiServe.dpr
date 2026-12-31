{ Runs modules for programs on other computers. Arti Studio puts it on a server when the
  deployment diagram lets a program on another one call its modules.

  The modules are those of Misihi.Modules: in the folder misihi next to the program, or where
  MISIHI_MODULES says. Misihi.Server describes the settings. They are in the environment variable
  MISIHI_SERVE, or in a file that is the only parameter. MisihiServe key makes a new key. }
program MisihiServe;

{$APPTYPE CONSOLE}

uses
  cthreads, BaseUnix, SysUtils, Misihi.Image, Misihi.Modules, Misihi.Server, Misihi.Tls;

const
  { systemd waits for 90 seconds. }
  CloseTime = 60000;

var
  Ends: Boolean;

procedure Signal(Number: LongInt); cdecl;
begin
  Ends := True;
end;

function Settings: string;
begin
  if ParamCount = 1 then
    Result := LoadBytes(ParamStr(1))
  else
    Result := GetEnvironmentVariable('MISIHI_SERVE');
  if (ParamCount > 1) or (Trim(Result) = '') then
    raise Exception.Create('Usage: MisihiServe <file with the settings>, or MisihiServe key');
end;

var
  Server: TModuleServer;
begin
  try
    if (ParamCount = 1) and (ParamStr(1) = 'key') then
    begin
      WriteLn(NewKey);
      Exit;
    end;
    FpSignal(SIGTERM, Signal);
    FpSignal(SIGINT, Signal);
    { A module that does not work shows now, and not with the first call. }
    DeployedModules.Start;
    Server := TModuleServer.Create(DeployedModules, Settings);
    try
      WriteLn(Format('Modules can be called at %s, port %d.', [Server.Host, Server.Port]));
      Flush(Output);
      while not Ends do
        Sleep(100);
      Server.Close(CloseTime);
    finally
      Server.Free;
    end;
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.Message);
      Halt(1);
    end;
  end;
end.
