(* Lets programs on other computers call the modules of this one. Each program has a name and a
  key of its own, and a list of the modules that it may call. Misihi.Remote is the other side,
  and says what goes through the connection.

  The settings are a JSON object:

    {"listen": "0.0.0.0", "port": 7707,
     "clients": {"shop": {"key": "<64 digits>", "modules": ["picture"]}}}

  The program needs cthreads as its first unit. *)
unit Misihi.Server;

interface

uses
  SysUtils, Classes, SyncObjs, Misihi.Machine, Misihi.Modules;

type
  EServerSettings = class(EModule);

  TModuleServer = class
  private
    FModules: TDeployedModules;
    FHost: string;
    FPort: Word;
    { Those that may call: the name, and a TClient }
    FClients: TStringList;
    FListener: Integer;
    FThread: TThread;
    { Of the threads of connections. FLock is for it and the counts. }
    FLock: TCriticalSection;
    FConnections: TList;
    FUnknown, FWorking: Integer;
    FClosing: Boolean;
    procedure ReadSettings(const Text: string);
    function FindKey(const Name: string; out Key: RawByteString): Boolean;
    function Answer(const Client: string; const Request: RawByteString;
      Progress: TModuleProgress; Source: TModuleSource): RawByteString;
    procedure Enter(Thread: TThread);
    procedure Leave(Thread: TThread; Known: Boolean);
    procedure Arrived(Socket: Integer);
  public
    { Opens the port, and serves in threads of its own. Raises EModule or ETls. The modules have
      to stay until the server is gone. }
    constructor Create(AModules: TDeployedModules; const Settings: string);
    { Takes no more calls, and gives those that run this time to end }
    procedure Close(Milliseconds: Integer);
    destructor Destroy; override;
    { The calls that run now }
    function Working: Integer;
    property Host: string read FHost;
    property Port: Word read FPort;
  end;

implementation

uses
  BaseUnix, Sockets, fpjson, jsonparser, Misihi.Pool, Misihi.Tls, Misihi.Remote;

const
  { Connections at the same time, and those of them that have not shown a key yet }
  MaxConnections = 512;
  MaxUnknown = 64;
  GreetTime = 5000;
  IdleTime = 60000;
  { Without any progress in the middle of a message }
  StallTime = 30000;
  { For a call that is on its way when the server ends }
  EndingTime = 300;
  Block = 65536;

type
  TClient = class
    Key: RawByteString;
    Modules: TStringList;
    constructor Create;
    destructor Destroy; override;
  end;

  TListener = class(TThread)
  private
    FServer: TModuleServer;
  protected
    procedure Execute; override;
  end;

  TConnectionThread = class(TThread)
  private
    FServer: TModuleServer;
    FSocket: Integer;
    { Set while it may be used. The lock of the server is for it. }
    FChannel: TTlsChannel;
    procedure Serve;
    { Sends all of it. See Serve }
    procedure Send(const Text: RawByteString);
    procedure Progress(Percent: Integer);
    { Asks the caller for a part of its source }
    function Part(Offset: Int64; Count: Integer): RawByteString;
  protected
    procedure Execute; override;
  end;

constructor TClient.Create;
begin
  inherited Create;
  Modules := TStringList.Create;
  Modules.CaseSensitive := True;
end;

destructor TClient.Destroy;
begin
  Modules.Free;
  inherited Destroy;
end;

{ TListener }

procedure TListener.Execute;
var
  Poll: tpollfd;
  Socket: Integer;
begin
  while not Terminated do
  begin
    Poll.fd := FServer.FListener;
    Poll.events := POLLIN;
    Poll.revents := 0;
    if FpPoll(@Poll, 1, 200) <= 0 then Continue;
    Socket := fpAccept(FServer.FListener, nil, nil);
    if Socket >= 0 then
      FServer.Arrived(Socket)
    else if (SocketError <> ESysEAGAIN) and (SocketError <> ESysEINTR) then
      { Such as too many open files, which gets better by itself }
      Sleep(100);
  end;
end;

{ TConnectionThread }

procedure TConnectionThread.Execute;
var
  Known: Boolean;
  Channel: TTlsChannel;
begin
  Known := False;
  Channel := nil;
  try
    try
      Channel := TTlsChannel.Accept(FSocket, FServer.FindKey, GetTickCount64 + GreetTime);
      FServer.FLock.Enter;
      FChannel := Channel;
      Dec(FServer.FUnknown);
      FServer.FLock.Leave;
      Known := True;
      Serve;
    except
      { The connection is over, and the other side sees that. Nobody else needs to know. }
    end;
  finally
    FServer.FLock.Enter;
    FChannel := nil;
    FServer.FLock.Leave;
    Channel.Free;
    FServer.Leave(Self, Known);
  end;
end;

procedure TConnectionThread.Send(const Text: RawByteString);
var
  At_, N: SizeInt;
begin
  At_ := 1;
  while At_ <= Length(Text) do
  begin
    N := Length(Text) - At_ + 1;
    if N > Block then
      N := Block;
    FChannel.Send(@Text[At_], N, GetTickCount64 + StallTime);
    Inc(At_, N);
  end;
end;

{ When the caller has gone, the exception ends the function, which nobody needs any more. }
procedure TConnectionThread.Progress(Percent: Integer);
begin
  Send(Bytes4(2) + AnsiChar(akProgress) + AnsiChar(Percent));
end;

function TConnectionThread.Part(Offset: Int64; Count: Integer): RawByteString;
var
  Head: RawByteString;
  Size: LongWord;
  At_, N: Integer;
begin
  Head := Bytes4(13) + AnsiChar(akPart) + Bytes4(Offset and $FFFFFFFF) + Bytes4(Offset shr 32) + Bytes4(Count);
  Send(Head);
  FChannel.Receive(@Size, 4, GetTickCount64 + StallTime);
  if LEtoN(Size) <> LongWord(Count) then
    raise EModule.Create('The caller has not sent what the module wants to read.');
  SetLength(Result, Count);
  At_ := 1;
  while At_ <= Count do
  begin
    N := Count - At_ + 1;
    if N > Block then
      N := Block;
    FChannel.Receive(@Result[At_], N, GetTickCount64 + StallTime);
    Inc(At_, N);
  end;
end;

procedure TConnectionThread.Serve;
var
  Size: LongWord;
  Request, Reply: RawByteString;
  Since: QWord;

  { The limit is for each part, so large messages may take long, but nobody can just wait. }
  procedure Receive(P: PByte; Count: SizeInt);
  var
    N: SizeInt;
  begin
    while Count > 0 do
    begin
      N := Block;
      if Count < N then
        N := Count;
      FChannel.Receive(P, N, GetTickCount64 + StallTime);
      Inc(P, N);
      Dec(Count, N);
    end;
  end;

  { A call may be on its way. The caller then knows that it can make it again. Bytes that nobody
    has read would throw this answer away with the connection, so they are taken a moment longer. }
  procedure SayEnding;
  var
    Limit: QWord;
    B: Byte;
  begin
    Reply := Bytes4(1) + AnsiChar(akEnding);
    Limit := GetTickCount64 + EndingTime;
    FChannel.Send(@Reply[1], Length(Reply), Limit);
    while GetTickCount64 < Limit do
      if FChannel.Wait(20) then
        FChannel.Receive(@B, 1, Limit);
  end;

begin
  Since := GetTickCount64;
  while True do
  begin
    if FServer.FClosing then
    begin
      SayEnding;
      Exit;
    end;
    if not FChannel.Wait(200) then
    begin
      if GetTickCount64 - Since >= IdleTime then Exit;
      Continue;
    end;
    Receive(@Size, 4);
    Size := LEtoN(Size);
    if (Size < 1) or (Size > MaxMessage) then Exit;
    SetLength(Request, Size);
    Receive(@Request[1], Size);
    FServer.FLock.Enter;
    { A call that has not begun can be made again somewhere else. }
    if FServer.FClosing then
    begin
      FServer.FLock.Leave;
      SayEnding;
      Exit;
    end;
    Inc(FServer.FWorking);
    FServer.FLock.Leave;
    try
      Reply := FServer.Answer(FChannel.Name, Request, Progress, Part);
      Request := '';
      Reply := Bytes4(Length(Reply)) + Reply;
      Send(Reply);
      Reply := '';
    finally
      FServer.FLock.Enter;
      Dec(FServer.FWorking);
      FServer.FLock.Leave;
    end;
    Since := GetTickCount64;
  end;
end;

{ TModuleServer }

constructor TModuleServer.Create(AModules: TDeployedModules; const Settings: string);
begin
  inherited Create;
  FListener := -1;
  FModules := AModules;
  FLock := TCriticalSection.Create;
  FConnections := TList.Create;
  FClients := TStringList.Create;
  FClients.CaseSensitive := True;
  FClients.OwnsObjects := True;
  ReadSettings(Settings);
  LoadTls;
  FListener := Listen(FHost, FPort);
  FThread := TListener.Create(True);
  TListener(FThread).FServer := Self;
  FThread.Start;
end;

procedure TModuleServer.ReadSettings(const Text: string);
var
  Data, Item: TJSONData;
  Json, List: TJSONObject;
  Client: TClient;
  Names: TStringList;
  Name: string;
  Number, I, J: Integer;

  procedure Need(Condition: Boolean; const Reason: string);
  begin
    if not Condition then
      raise EServerSettings.Create('The settings of the server: ' + Reason);
  end;

begin
  Data := nil;
  Names := TStringList.Create;
  try
    try
      Data := GetJSON(Text);
    except
      { The text of the exception may have a part of a key. }
      Need(False, 'they are no JSON.');
    end;
    Need(Data is TJSONObject, 'they have to be an object.');
    Json := TJSONObject(Data);
    for I := 0 to Json.Count - 1 do
      Need((Json.Names[I] = 'listen') or (Json.Names[I] = 'port') or (Json.Names[I] = 'clients'),
        Json.Names[I] + ' is unknown.');
    FHost := Json.Get('listen', '0.0.0.0');
    Item := Json.Find('port');
    Number := DefaultPort;
    if Item <> nil then
    begin
      Need((Item is TJSONIntegerNumber) and (Item.AsInteger >= 0) and (Item.AsInteger <= 65535),
        'port is a number up to 65535.');
      Number := Item.AsInteger;
    end;
    FPort := Number;
    List := Json.Find('clients', jtObject) as TJSONObject;
    Need((List <> nil) and (List.Count > 0), 'clients is missing.');
    FModules.GetNames(Names);
    for I := 0 to List.Count - 1 do
    begin
      Name := List.Names[I];
      Need((Name <> '') and (Length(Name) <= MaxName), Name + ' is no name of a client.');
      Need(FClients.IndexOf(Name) < 0, Name + ' is there twice.');
      Need(List.Items[I] is TJSONObject, Name + ' has to be an object.');
      Client := TClient.Create;
      FClients.AddObject(Name, Client);
      Json := TJSONObject(List.Items[I]);
      try
        Client.Key := KeyOf(Json.Get('key', ''));
      except
        on E: ETls do Need(False, Name + ': ' + E.Message);
      end;
      Item := Json.Find('modules', jtArray);
      Need(Item <> nil, Name + ' has no modules.');
      for J := 0 to Item.Count - 1 do
      begin
        Need(Item.Items[J].JSONType = jtString, Name + ': modules are names.');
        Need(Names.IndexOf(Item.Items[J].AsString) >= 0,
          Format('%s may call the module %s, which is not here.', [Name, Item.Items[J].AsString]));
        Client.Modules.Add(Item.Items[J].AsString);
      end;
    end;
  finally
    Names.Free;
    Data.Free;
  end;
end;

procedure TModuleServer.Close(Milliseconds: Integer);
var
  Limit: QWord;
  I, Count: Integer;
begin
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  if FListener >= 0 then
    FpClose(FListener);
  FListener := -1;
  FLock.Enter;
  FClosing := True;
  FLock.Leave;
  Limit := GetTickCount64 + QWord(Milliseconds);
  repeat
    FLock.Enter;
    Count := FConnections.Count;
    { Their functions end by themselves, but nobody waits for the answers any more. }
    if GetTickCount64 >= Limit then
      for I := 0 to Count - 1 do
        if TConnectionThread(FConnections[I]).FChannel <> nil then
          TConnectionThread(FConnections[I]).FChannel.Abort;
    FLock.Leave;
    if Count > 0 then
      Sleep(20);
  until Count = 0;
end;

destructor TModuleServer.Destroy;
begin
  if FConnections <> nil then
    Close(0);
  FClients.Free;
  FConnections.Free;
  FLock.Free;
  inherited Destroy;
end;

function TModuleServer.Working: Integer;
begin
  FLock.Enter;
  Result := FWorking;
  FLock.Leave;
end;

procedure TModuleServer.Enter(Thread: TThread);
begin
  FLock.Enter;
  FConnections.Add(Thread);
  Inc(FUnknown);
  FLock.Leave;
end;

procedure TModuleServer.Leave(Thread: TThread; Known: Boolean);
begin
  FLock.Enter;
  if not Known then
    Dec(FUnknown);
  { The server may be gone right after this. }
  FConnections.Remove(Thread);
  FLock.Leave;
end;

procedure TModuleServer.Arrived(Socket: Integer);
var
  Thread: TConnectionThread;
  Full: Boolean;
begin
  FLock.Enter;
  Full := (FConnections.Count >= MaxConnections) or (FUnknown >= MaxUnknown);
  FLock.Leave;
  if Full then
  begin
    FpClose(Socket);
    Exit;
  end;
  Thread := TConnectionThread.Create(True);
  Thread.FreeOnTerminate := True;
  Thread.FServer := Self;
  Thread.FSocket := Socket;
  Enter(Thread);
  Thread.Start;
end;

{ The list does not change after the constructor. }
function TModuleServer.FindKey(const Name: string; out Key: RawByteString): Boolean;
var
  I: Integer;
begin
  I := FClients.IndexOf(Name);
  Result := I >= 0;
  if Result then
    Key := TClient(FClients.Objects[I]).Key;
end;

function TModuleServer.Answer(const Client: string; const Request: RawByteString;
  Progress: TModuleProgress; Source: TModuleSource): RawByteString;
var
  At_: Integer;
  SourceSize: Int64;
  Time: LongWord;
  Module, Func: string;

  function Text: string;
  var
    Size: Integer;
  begin
    if At_ > Length(Request) then
      raise EModule.Create('The call cannot be read.');
    Size := Ord(Request[At_]);
    if At_ + Size > Length(Request) then
      raise EModule.Create('The call cannot be read.');
    Result := Copy(Request, At_ + 1, Size);
    Inc(At_, Size + 1);
  end;

  function Said(Kind: Byte; const Text: RawByteString): RawByteString;
  begin
    Result := AnsiChar(Kind) + Text;
  end;

begin
  try
    if Ord(Request[1]) = CallVersion then
      Progress := nil
    else if (Ord(Request[1]) <> ProgressVersion) and (Ord(Request[1]) <> SourceVersion) then
      raise EModule.CreateFmt('The server only knows calls up to version %d. Bring both sides to the same misihi-nano.',
        [SourceVersion]);
    if Length(Request) < 5 then
      raise EModule.Create('The call cannot be read.');
    Move(Request[2], Time, 4);
    Time := LEtoN(Time);
    At_ := 6;
    Module := Text;
    Func := Text;
    { The same answer for modules that are not there, so that nobody can look for them }
    if TClient(FClients.Objects[FClients.IndexOf(Client)]).Modules.IndexOf(Module) < 0 then
      raise EModule.CreateFmt('%s may not call a module %s here.', [Client, Module]);
    SourceSize := 0;
    if Ord(Request[1]) = SourceVersion then
    begin
      if At_ + 7 > Length(Request) then
        raise EModule.Create('The call cannot be read.');
      Move(Request[At_], SourceSize, 8);
      SourceSize := LEtoN(SourceSize);
      if SourceSize < 0 then
        raise EModule.Create('The call cannot be read.');
      Inc(At_, 8);
    end
    else
      Source := nil;
    if Time < 1 then
      Time := 1;
    if Time > 24 * 60 * 60 * 1000 then
      Time := 24 * 60 * 60 * 1000;
    Result := Said(akAnswer, FModules.Pool(Module).Call(Func, Copy(Request, At_, MaxInt), Time, Progress,
      Source, SourceSize, Client));
    if Length(Result) > MaxMessage then
      raise EModule.Create('The answer of the module is too large.');
  except
    on E: EModuleFailed do Result := Said(akFailed, E.Message);
    on E: EModuleGone do Result := Said(akGone, E.Message);
    on E: EModuleTimeout do Result := Said(akTimeout, E.Message);
    on E: EModuleBusy do Result := Said(akBusy, E.Message);
    on E: Exception do Result := Said(akRefused, E.Message);
  end;
end;

end.
