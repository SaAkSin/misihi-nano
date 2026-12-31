{ Calls the functions of a module that runs on another computer. Misihi.Server, or its program
  MisihiServe, is on the other side.

  What goes through the channel of Misihi.Tls, with all numbers in little endian:

    a call:     size: 4 bytes, of what follows
                version: 1 byte, 1, or 2 if the caller wants to know how much is done, or 3 if it
                         also has a source
                time: 4 bytes, the milliseconds that the caller still waits
                the name of the module, and that of the function: a byte with the size, the text
                the size of the source: 8 bytes, only for version 3
                the data
    an answer:  size: 4 bytes, of what follows
                kind: 1 byte, one of the constants below
                the answer, or the text of the exception
    before it:  size: 4 bytes, 2
                kind: 1 byte, akProgress
                how much is done: 1 byte, in percent
                Any number of them, and only from version 2 on
    or:         size: 4 bytes, 13
                kind: 1 byte, akPart
                a place in the source: 8 bytes, and a count: 4 bytes, up to 1 MB
                The caller sends the count as 4 bytes, and this part of the source.

  An answer looks the same in all versions, so that a server can refuse a version that it does
  not know.

  A connection has one call at a time. Several threads use several connections, and the
  connections stay open for the next calls. }
unit Misihi.Remote;

interface

uses
  SysUtils, Classes, SyncObjs, Misihi.Machine, Misihi.Pool, Misihi.Tls;

const
  CallVersion = 1;
  ProgressVersion = 2;
  SourceVersion = 3;
  akAnswer = 0;
  akFailed = 1;
  akGone = 2;
  akTimeout = 3;
  akBusy = 4;
  akRefused = 5;
  akProgress = 6;
  { The server ends and has not started the function. It may also come without a call. }
  akEnding = 7;
  akPart = 8;
  MaxPart = 1024 * 1024;
  { As for a module on this computer }
  MaxMessage = 64 * 1024 * 1024;
  { The usual port of MisihiServe }
  DefaultPort = 7707;

type
  { The other computer cannot be reached, or does not take the key. The function was not
    started, so the caller may try again. }
  EModuleAway = class(EModule);
  { The connection has ended during a call. The function may have run, or may still run. }
  EModuleLost = class(EModule);

  TRemoteSettings = record
    { Such as 192.168.0.10:7707 }
    Address: string;
    { Of this program, as the other side knows it }
    Client: string;
    Key: RawByteString;
    { What the other side calls the module }
    Module: string;
    { Milliseconds for a call, with the way there and back }
    Timeout: Integer;
  end;

  TRemoteModule = class
  private
    FLock: TCriticalSection;
    FSettings: TRemoteSettings;
    { The connections that are open and wait. The last one was used last. }
    FIdle: TList;
    { Grows with each change of the settings. Connections of before are not used again. }
    FRound: Integer;
    function Take(const Settings: TRemoteSettings; Round: Integer; Fresh: Boolean; Limit: QWord;
      out Reused: Boolean): TTlsChannel;
    procedure Give(Channel: TTlsChannel; Round: Integer);
    procedure DropAll;
  public
    { Does not connect yet }
    constructor Create(const Settings: TRemoteSettings);
    { No call may be running. }
    destructor Destroy; override;
    { Raises what TModulePool.Call raises on the other computer, or EModuleAway or EModuleLost.
      Never calls a function twice. Any number of threads may call }
    function Call(const Func: string; const Data: RawByteString = '';
      Progress: TModuleProgress = nil; Source: TModuleSource = nil; SourceSize: Int64 = 0): RawByteString;
    { For the next calls. Those that run end with the old settings. }
    procedure Change(const Settings: TRemoteSettings);
    property Settings: TRemoteSettings read FSettings;
  end;

{ A number as four bytes }
function Bytes4(Value: LongWord): RawByteString;

implementation

const
  { The other side closes connections after a minute without a call. }
  IdleTime = 30000;
  { The other side says why it took too long. This is the time for that to come here. }
  Grace = 1000;
  { For a computer that is away, so that a long time limit does not hide it }
  AwayTime = 8000;
  { Before the next try, when the server says that it ends }
  EndingTime = 50;
  { How often a connection may end before the other side has greeted }
  Greetings = 3;

type
  TIdle = class
    Channel: TTlsChannel;
    Since: QWord;
    destructor Destroy; override;
  end;

destructor TIdle.Destroy;
begin
  Channel.Free;
  inherited Destroy;
end;

function Bytes4(Value: LongWord): RawByteString;
begin
  Value := NtoLE(Value);
  SetLength(Result, 4);
  Move(Value, Result[1], 4);
end;

constructor TRemoteModule.Create(const Settings: TRemoteSettings);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FIdle := TList.Create;
  FSettings := Settings;
end;

destructor TRemoteModule.Destroy;
begin
  if FIdle <> nil then
    DropAll;
  FIdle.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TRemoteModule.DropAll;
var
  I: Integer;
begin
  for I := 0 to FIdle.Count - 1 do
    TIdle(FIdle[I]).Free;
  FIdle.Clear;
end;

procedure TRemoteModule.Change(const Settings: TRemoteSettings);
begin
  FLock.Enter;
  try
    FSettings := Settings;
    Inc(FRound);
    DropAll;
  finally
    FLock.Leave;
  end;
end;

function TRemoteModule.Take(const Settings: TRemoteSettings; Round: Integer; Fresh: Boolean;
  Limit: QWord; out Reused: Boolean): TTlsChannel;
var
  Item: TIdle;
  Count: Integer;
begin
  Reused := True;
  while not Fresh do
  begin
    Item := nil;
    FLock.Enter;
    if (FIdle.Count > 0) and (Round = FRound) then
    begin
      Item := TIdle(FIdle.Last);
      FIdle.Delete(FIdle.Count - 1);
    end;
    FLock.Leave;
    if Item = nil then Break;
    Result := Item.Channel;
    { The other side may have ended or started again meanwhile. }
    if (GetTickCount64 - Item.Since < IdleTime) and Result.Quiet then
    begin
      Item.Channel := nil;
      Item.Free;
      Exit;
    end;
    Item.Free;
  end;
  Reused := False;
  if Limit > GetTickCount64 + AwayTime then
    Limit := GetTickCount64 + AwayTime;
  Count := 0;
  repeat
    try
      Exit(TTlsChannel.Connect(Settings.Address, Settings.Client, Settings.Key, Limit));
    except
      on E: ETls do
      begin
        Inc(Count);
        { A server that ends closes those that it has not greeted yet. }
        if not (E is ETlsSilent) or (Count > Greetings) or (GetTickCount64 + EndingTime >= Limit) then
          raise EModuleAway.CreateFmt('The module %s on %s cannot be called. %s',
            [Settings.Module, Settings.Address, E.Message]);
      end;
    end;
    Sleep(EndingTime);
  until False;
end;

procedure TRemoteModule.Give(Channel: TTlsChannel; Round: Integer);
var
  Item: TIdle;
begin
  Item := TIdle.Create;
  Item.Channel := Channel;
  Item.Since := GetTickCount64;
  FLock.Enter;
  if Round = FRound then
  begin
    FIdle.Add(Item);
    Item := nil;
    { The first one was used longest ago. }
    if GetTickCount64 - TIdle(FIdle[0]).Since >= IdleTime then
    begin
      Item := TIdle(FIdle[0]);
      FIdle.Delete(0);
    end;
  end;
  FLock.Leave;
  Item.Free;
end;

function TRemoteModule.Call(const Func: string; const Data: RawByteString;
  Progress: TModuleProgress; Source: TModuleSource; SourceSize: Int64): RawByteString;
var
  Channel: TTlsChannel;
  Settings: TRemoteSettings;
  Round, Left, Last: Integer;
  Limit, Time: QWord;
  Head: RawByteString;
  Size, Count: LongWord;
  Offset: Int64;
  Part: RawByteString;
  Version, Kind: Byte;
  Reused, Fresh: Boolean;
  Away: QWord;

  procedure TooLate;
  begin
    raise EModuleTimeout.CreateFmt('The module %s on %s did not answer in time.',
      [Settings.Module, Settings.Address]);
  end;

begin
  if (Func = '') or (Length(Func) > 255) then
    raise EModule.Create('The name of a function has 1 to 255 bytes.');
  if Length(Data) > MaxMessage - 1024 then
    raise EModule.Create('The data for the module is too large.');
  FLock.Enter;
  Settings := FSettings;
  Round := FRound;
  FLock.Leave;
  Limit := GetTickCount64 + QWord(Settings.Timeout);
  Fresh := False;
  Away := 0;
  Version := CallVersion;
  if Assigned(Progress) then
    Version := ProgressVersion;
  if Assigned(Source) then
    Version := SourceVersion;
  Last := -1;
  repeat
    Channel := Take(Settings, Round, Fresh, Limit, Reused);
    try
      Time := GetTickCount64;
      if Time >= Limit then
        raise EModuleAway.CreateFmt('There was no connection to %s in time.', [Settings.Address]);
      Left := Limit - Time;
      Head := AnsiChar(Version) + Bytes4(Left) + AnsiChar(Length(Settings.Module)) + Settings.Module +
        AnsiChar(Length(Func)) + Func;
      if Version = SourceVersion then
        Head := Head + Bytes4(SourceSize and $FFFFFFFF) + Bytes4(SourceSize shr 32);
      Head := Bytes4(Length(Head) + Length(Data)) + Head;
      try
        { The last byte goes alone. Without it the other side starts nothing, so until then
          everything can be done again. }
        Head := Head + Data;
        Channel.Send(@Head[1], Length(Head) - 1, Limit);
      except
        on E: ETls do
        begin
          FreeAndNil(Channel);
          if E is ETlsTimeout then
            raise EModuleAway.CreateFmt('The data did not get to %s in time.', [Settings.Address]);
          if not Reused then
            raise EModuleAway.CreateFmt('The connection to %s has ended before the call.', [Settings.Address]);
          Fresh := True;
          Continue;
        end;
      end;
      try
        Channel.Send(@Head[Length(Head)], 1, Limit);
        Head := '';
        repeat
          Channel.Receive(@Size, 4, Limit + Grace);
          Size := LEtoN(Size);
          if (Size < 1) or (Size > MaxMessage) then
            raise ETlsClosed.Create('The answer is none.');
          Channel.Receive(@Kind, 1, Limit + Grace);
          if (Kind = akPart) and (Size = 13) and Assigned(Source) then
          begin
            Channel.Receive(@Offset, 8, Limit + Grace);
            Channel.Receive(@Count, 4, Limit + Grace);
            Offset := LEtoN(Offset);
            Count := LEtoN(Count);
            if (Count < 1) or (Count > MaxPart) or (Offset < 0) or (Offset > SourceSize - Count) then
              raise ETlsClosed.Create('The answer is none.');
            Part := Source(Offset, Count);
            if Length(Part) <> Count then
              raise EModule.Create('The source has not given what the module wants to read.');
            { The other side has the timeout for the whole. Here it is one without any sign. }
            Limit := GetTickCount64 + QWord(Settings.Timeout);
            Part := Bytes4(Count) + Part;
            Channel.Send(@Part[1], Length(Part), Limit);
            Continue;
          end;
          if Kind <> akProgress then Break;
          if (Size <> 2) or (Version = CallVersion) then
            raise ETlsClosed.Create('The answer is none.');
          Channel.Receive(@Kind, 1, Limit + Grace);
          if not Assigned(Progress) or (Kind > 100) or (Kind <= Last) then Continue;
          Last := Kind;
          Progress(Last);
        until False;
        SetLength(Result, Size - 1);
        if Result <> '' then
          Channel.Receive(@Result[1], Length(Result), Limit + Grace);
      except
        on E: ETlsTimeout do TooLate;
        on E: ETls do
          raise EModuleLost.CreateFmt('The connection to %s has ended during the call of %s. ' +
            'The function may have run.', [Settings.Address, Func]);
      end;
      if Kind = akEnding then
      begin
        FreeAndNil(Channel);
        { It may start again, or another one takes its place. }
        if Away = 0 then
          Away := GetTickCount64 + AwayTime;
        if GetTickCount64 >= Away then
          raise EModuleAway.CreateFmt('The module %s on %s cannot be called. Its server ends.',
            [Settings.Module, Settings.Address]);
        Fresh := True;
        Sleep(EndingTime);
        Continue;
      end;
    except
      Channel.Free;
      raise;
    end;
    Give(Channel, Round);
    Break;
  until False;
  case Kind of
    akAnswer: ;
    akFailed: raise EModuleFailed.Create(Result);
    akGone: raise EModuleGone.Create(Result);
    akTimeout: raise EModuleTimeout.Create(Result);
    akBusy: raise EModuleBusy.Create(Result);
  else
    raise EModule.Create(Result);
  end;
end;

end.
