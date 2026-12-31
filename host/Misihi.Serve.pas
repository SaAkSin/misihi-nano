{ The program MisihiServe, as a procedure. A program of your own can serve modules in the same way
  and give them callbacks (see Misihi.Callbacks):

    program OrdersServe;
    uses cthreads, OrdersDb, OrdersHostServe, Misihi.Serve;
    begin
      ProvideOrders(TOrdersDb.Create('orders.sqlite'));
      ServeModules;
    end.

  The modules are those of Misihi.Modules: in the folder misihi next to the program, or where
  MISIHI_MODULES says. Misihi.Server describes the settings. They are in the environment variable
  MISIHI_SERVE, or in a file that is the only parameter. With the parameter key it makes a new key. }
unit Misihi.Serve;

interface

{ Until the program gets SIGTERM or SIGINT. Writes a line for each callback }
procedure ServeModules;

implementation

uses
  BaseUnix, SysUtils, Misihi.Image, Misihi.Callbacks, Misihi.Modules, Misihi.Server, Misihi.Tls;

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
    raise Exception.Create('Usage: ' + ExtractFileName(ParamStr(0)) +
      ' <file with the settings>, or key');
end;

procedure ServeModules;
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
    AddCallbackInterceptor(TCallbackLog.Create);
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
end;

end.
