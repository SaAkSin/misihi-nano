{ A connection between two programs that have the same key, through TCP and TLS 1.3.

  The key takes the place of certificates. TLS calls this a PSK: each side proves that it has
  the key without sending it, and every connection is encrypted with other keys, so somebody
  who gets the key later cannot read what was sent before. OpenSSL does all of that. Only
  libssl 1.1.1 or 3 is needed, and it is loaded when it is first needed. Linux has it. On a
  Mac Homebrew has it: brew install openssl@3. The one of macOS cannot be used by programs.

  A channel belongs to one thread at a time. All limits are times of GetTickCount64. }
unit Misihi.Tls;

interface

uses
  SysUtils;

const
  { Of a key, in bytes. As text it has two digits for each of them. }
  KeySize = 32;
  { Of the name of a program }
  MaxName = 64;

type
  ETls = class(Exception);
  { The other side has gone, or the network has }
  ETlsClosed = class(ETls);
  ETlsTimeout = class(ETls);
  { Somebody is there, but without the same key }
  ETlsRefused = class(ETls);
  { It has closed the connection without a word about the key. It may also be ending. }
  ETlsSilent = class(ETlsRefused);

  { Gives the key of a program that wants to connect. False when there is none }
  TFindKey = function(const Name: string; out Key: RawByteString): Boolean of object;

  TTlsChannel = class
  private
    FSocket: Integer;
    FContext, FSsl, FIn, FOut: Pointer;
    FName: string;
    FKey: RawByteString;
    FFindKey: TFindKey;
    procedure Prepare(IsServer: Boolean);
    procedure Greet(Limit: QWord);
    procedure Flush(Limit: QWord);
    procedure Fill(Limit: QWord);
    procedure Step(Value: Integer; Limit: QWord);
  public
    { Connects to Address, such as 192.168.0.10:7707. While nobody listens there it tries again,
      because a program that starts again is back within seconds. }
    constructor Connect(const Address, Name: string; const Key: RawByteString; Limit: QWord);
    { The other side of a connection that has come in. The channel closes the socket, also when
      there is an exception. }
    constructor Accept(ASocket: Integer; FindKey: TFindKey; Limit: QWord);
    destructor Destroy; override;
    procedure Send(P: PByte; Count: SizeInt; Limit: QWord);
    procedure Receive(P: PByte; Count: SizeInt; Limit: QWord);
    { Whether it is still open, and nothing has come that nobody has asked for }
    function Quiet: Boolean;
    { Waits until something comes, or the other side goes. False after that time }
    function Wait(Milliseconds: Integer): Boolean;
    { Ends what another thread does with it. The only call for other threads }
    procedure Abort;
    { Who the other side of Accept is }
    property Name: string read FName;
  end;

{ Loads OpenSSL, from any thread. Raises ETls without it }
procedure LoadTls;
{ A new key as text }
function NewKey: string;
{ The bytes of a key. Raises ETls when it is none }
function KeyOf(const Text: string): RawByteString;
{ Takes host:port or [IPv6]:port apart. Raises ETls }
procedure SplitAddress(const Address: string; out Host: string; out Port: Word);
{ Opens a port. Port 0 takes a free one, and is that one then. }
function Listen(const Host: string; var Port: Word): Integer;

implementation

uses
  {$ifdef UNIX}BaseUnix, Sockets, DynLibs,{$endif} Classes;

const
  FD_CLOEXEC = 1;
  TLS1_3 = $0304;
  CTRL_PENDING = 10;
  CTRL_SET_MIN_VERSION = 123;
  WANT_READ = 2;
  WANT_WRITE = 3;
  VERIFY_PEER = 1;
  Block = 65536;
  { The time to see that a computer does not answer, before the next address of it }
  ConnectTime = 5000;
  RetryTime = 200;
  {$ifdef DARWIN}
  MSG_DONTWAIT = $80;
  SendFlags = MSG_DONTWAIT;
  KEEP_IDLE = $10;
  KEEP_INTERVAL = $101;
  KEEP_COUNT = $102;
  IPV6_ONLY = 27;
  Places: array[0..3] of string = ('/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib',
    '/usr/local/opt/openssl@3/lib/libssl.3.dylib', '/opt/homebrew/lib/libssl.3.dylib',
    '/usr/local/lib/libssl.3.dylib');
  Advice = 'Install it with: brew install openssl@3';
  {$else}
  SendFlags = MSG_DONTWAIT or MSG_NOSIGNAL;
  KEEP_IDLE = 4;
  KEEP_INTERVAL = 5;
  KEEP_COUNT = 6;
  IPV6_ONLY = 26;
  Places: array[0..1] of string = ('libssl.so.3', 'libssl.so.1.1');
  Advice = 'On Debian and Ubuntu, this installs it: apt install openssl';
  {$endif}
  TCP_NO_DELAY = 1;
  PROTO_TCP = 6;
  PROTO_IPV6 = 41;

type
  { The last two change places on a Mac. }
  PAddrInfo = ^TAddrInfo;
  TAddrInfo = record
    Flags, Family, SockType, Protocol: LongInt;
    AddrLen: LongWord;
    {$ifdef DARWIN}
    CanonName: PAnsiChar;
    Addr: psockaddr;
    {$else}
    Addr: psockaddr;
    CanonName: PAnsiChar;
    {$endif}
    Next: PAddrInfo;
  end;

  TClientKey = function(Ssl: Pointer; Hint: PAnsiChar; Identity: PAnsiChar; MaxIdentity: LongWord;
    Key: PByte; MaxKey: LongWord): LongWord; cdecl;
  TServerKey = function(Ssl: Pointer; Identity: PAnsiChar; Key: PByte; MaxKey: LongWord): LongWord; cdecl;

var
  Lock: TRTLCriticalSection;
  Loaded: Boolean;

  TLS_method: function: Pointer; cdecl;
  SSL_CTX_new: function(Method: Pointer): Pointer; cdecl;
  SSL_CTX_free: procedure(Context: Pointer); cdecl;
  SSL_CTX_ctrl: function(Context: Pointer; Command: LongInt; Value: PtrInt; P: Pointer): PtrInt; cdecl;
  SSL_CTX_set_ciphersuites: function(Context: Pointer; Names: PAnsiChar): LongInt; cdecl;
  SSL_CTX_set_verify: procedure(Context: Pointer; Mode: LongInt; Callback: Pointer); cdecl;
  SSL_CTX_set_num_tickets: function(Context: Pointer; Count: PtrUInt): LongInt; cdecl;
  SSL_CTX_set_psk_client_callback: procedure(Context: Pointer; Callback: TClientKey); cdecl;
  SSL_CTX_set_psk_server_callback: procedure(Context: Pointer; Callback: TServerKey); cdecl;
  SSL_new: function(Context: Pointer): Pointer; cdecl;
  SSL_free: procedure(Ssl: Pointer); cdecl;
  SSL_set_bio: procedure(Ssl, Reads, Writes: Pointer); cdecl;
  SSL_set_connect_state: procedure(Ssl: Pointer); cdecl;
  SSL_set_accept_state: procedure(Ssl: Pointer); cdecl;
  SSL_set_ex_data: function(Ssl: Pointer; Index: LongInt; Data: Pointer): LongInt; cdecl;
  SSL_get_ex_data: function(Ssl: Pointer; Index: LongInt): Pointer; cdecl;
  SSL_do_handshake: function(Ssl: Pointer): LongInt; cdecl;
  SSL_session_reused: function(Ssl: Pointer): LongInt; cdecl;
  SSL_get_error: function(Ssl: Pointer; Value: LongInt): LongInt; cdecl;
  SSL_read: function(Ssl: Pointer; Data: Pointer; Count: LongInt): LongInt; cdecl;
  SSL_write: function(Ssl: Pointer; Data: Pointer; Count: LongInt): LongInt; cdecl;
  { These are in libcrypto, which libssl brings with it. }
  BIO_new: function(Method: Pointer): Pointer; cdecl;
  BIO_s_mem: function: Pointer; cdecl;
  BIO_read: function(Bio: Pointer; Data: Pointer; Count: LongInt): LongInt; cdecl;
  BIO_write: function(Bio: Pointer; Data: Pointer; Count: LongInt): LongInt; cdecl;
  BIO_ctrl: function(Bio: Pointer; Command: LongInt; Value: PtrInt; P: Pointer): PtrInt; cdecl;
  ERR_clear_error: procedure; cdecl;

function getaddrinfo(Host, Service: PAnsiChar; Hints: PAddrInfo; out List: PAddrInfo): LongInt;
  cdecl; external 'c';
procedure freeaddrinfo(List: PAddrInfo); cdecl; external 'c';

procedure LoadTls;
var
  Handle: TLibHandle;
  Name: string;

  function Find(const Func: string): Pointer;
  begin
    Result := GetProcAddress(Handle, Func);
    if Result = nil then
      raise ETls.CreateFmt('OpenSSL has no %s. It has to be 1.1.1 or 3.', [Func]);
  end;

begin
  EnterCriticalSection(Lock);
  try
    if Loaded then Exit;
    Handle := NilHandle;
    Name := GetEnvironmentVariable('MISIHI_LIBSSL');
    if Name <> '' then
      Handle := LoadLibrary(Name)
    else
      for Name in Places do
      begin
        Handle := LoadLibrary(Name);
        if Handle <> NilHandle then Break;
      end;
    if Handle = NilHandle then
      raise ETls.Create('OpenSSL cannot be loaded, which modules on other computers need. ' + Advice);
    @TLS_method := Find('TLS_method');
    @SSL_CTX_new := Find('SSL_CTX_new');
    @SSL_CTX_free := Find('SSL_CTX_free');
    @SSL_CTX_ctrl := Find('SSL_CTX_ctrl');
    @SSL_CTX_set_ciphersuites := Find('SSL_CTX_set_ciphersuites');
    @SSL_CTX_set_verify := Find('SSL_CTX_set_verify');
    @SSL_CTX_set_num_tickets := Find('SSL_CTX_set_num_tickets');
    @SSL_CTX_set_psk_client_callback := Find('SSL_CTX_set_psk_client_callback');
    @SSL_CTX_set_psk_server_callback := Find('SSL_CTX_set_psk_server_callback');
    @SSL_new := Find('SSL_new');
    @SSL_free := Find('SSL_free');
    @SSL_set_bio := Find('SSL_set_bio');
    @SSL_set_connect_state := Find('SSL_set_connect_state');
    @SSL_set_accept_state := Find('SSL_set_accept_state');
    @SSL_set_ex_data := Find('SSL_set_ex_data');
    @SSL_get_ex_data := Find('SSL_get_ex_data');
    @SSL_do_handshake := Find('SSL_do_handshake');
    @SSL_session_reused := Find('SSL_session_reused');
    @SSL_get_error := Find('SSL_get_error');
    @SSL_read := Find('SSL_read');
    @SSL_write := Find('SSL_write');
    @BIO_new := Find('BIO_new');
    @BIO_s_mem := Find('BIO_s_mem');
    @BIO_read := Find('BIO_read');
    @BIO_write := Find('BIO_write');
    @BIO_ctrl := Find('BIO_ctrl');
    @ERR_clear_error := Find('ERR_clear_error');
    Loaded := True;
  finally
    LeaveCriticalSection(Lock);
  end;
end;

{ Keys }

function NewKey: string;
var
  Bytes: array[0..KeySize - 1] of Byte;
  Stream: TFileStream;
  I: Integer;
begin
  Stream := TFileStream.Create('/dev/urandom', fmOpenRead or fmShareDenyNone);
  try
    Stream.ReadBuffer(Bytes, SizeOf(Bytes));
  finally
    Stream.Free;
  end;
  Result := '';
  for I := 0 to High(Bytes) do
    Result := Result + LowerCase(IntToHex(Bytes[I], 2));
end;

function KeyOf(const Text: string): RawByteString;
var
  I, Value: Integer;
begin
  Result := '';
  if Length(Text) = 2 * KeySize then
    for I := 0 to KeySize - 1 do
    begin
      if not (Text[2 * I + 1] in ['0'..'9', 'a'..'f', 'A'..'F']) or
        not TryStrToInt('$' + Copy(Text, 2 * I + 1, 2), Value) then Break;
      Result := Result + AnsiChar(Value);
    end;
  if Length(Result) <> KeySize then
    raise ETls.CreateFmt('A key has %d digits from 0 to f.', [2 * KeySize]);
end;

procedure SplitAddress(const Address: string; out Host: string; out Port: Word);
var
  At_, Number: Integer;
begin
  At_ := LastDelimiter(':', Address);
  Host := Copy(Address, 1, At_ - 1);
  if (Length(Host) > 2) and (Host[1] = '[') and (Host[Length(Host)] = ']') then
    Host := Copy(Host, 2, Length(Host) - 2)
  else if Pos(':', Host) > 0 then
    Host := '';
  if (Host = '') or not TryStrToInt(Copy(Address, At_ + 1, MaxInt), Number) or
    (Number < 1) or (Number > 65535) then
    raise ETls.CreateFmt('%s is no address with a port, such as 192.168.0.10:7707.', [Address]);
  Port := Number;
end;

{ Sockets }

function LookUp(const Host: string; Port: Word; Flags: Integer): PAddrInfo;
var
  Hints: TAddrInfo;
begin
  FillChar(Hints, SizeOf(Hints), 0);
  Hints.SockType := SOCK_STREAM;
  Hints.Flags := Flags;
  if getaddrinfo(PAnsiChar(AnsiString(Host)), PAnsiChar(AnsiString(IntToStr(Port))), @Hints, Result) <> 0 then
    raise ETlsClosed.CreateFmt('There is no computer with the name %s.', [Host]);
end;

procedure SetNumber(Socket, Level, Name, Value: Integer);
begin
  { Without one of them everything still works. }
  fpSetSockOpt(Socket, Level, Name, @Value, SizeOf(Value));
end;

{ A computer that loses its power says nothing. The system asks it after 10 seconds of silence,
  and closes the connection when no answer comes for 15 more. }
procedure SetUp(Socket: Integer);
begin
  FpFcntl(Socket, F_SETFD, FD_CLOEXEC);
  FpFcntl(Socket, F_SETFL, FpFcntl(Socket, F_GETFL, 0) or O_NONBLOCK);
  {$ifdef DARWIN}
  SetNumber(Socket, SOL_SOCKET, SO_NOSIGPIPE, 1);
  {$endif}
  SetNumber(Socket, PROTO_TCP, TCP_NO_DELAY, 1);
  SetNumber(Socket, SOL_SOCKET, SO_KEEPALIVE, 1);
  SetNumber(Socket, PROTO_TCP, KEEP_IDLE, 10);
  SetNumber(Socket, PROTO_TCP, KEEP_INTERVAL, 5);
  SetNumber(Socket, PROTO_TCP, KEEP_COUNT, 3);
end;

function Listen(const Host: string; var Port: Word): Integer;
var
  Info: PAddrInfo;
  Address: array[0..127] of Byte;
  Size: TSockLen;
begin
  Info := LookUp(Host, Port, 1 { passive });
  try
    Result := fpSocket(Info^.Family, SOCK_STREAM, 0);
    if Result < 0 then
      raise ETls.Create('There is no socket: ' + SysErrorMessage(SocketError));
    FpFcntl(Result, F_SETFD, FD_CLOEXEC);
    FpFcntl(Result, F_SETFL, FpFcntl(Result, F_GETFL, 0) or O_NONBLOCK);
    SetNumber(Result, SOL_SOCKET, SO_REUSEADDR, 1);
    { :: is every address, also those of IPv4 }
    if Info^.Family = AF_INET6 then
      SetNumber(Result, PROTO_IPV6, IPV6_ONLY, 0);
    if (fpBind(Result, Info^.Addr, Info^.AddrLen) <> 0) or (fpListen(Result, 128) <> 0) then
    begin
      Size := SocketError;
      FpClose(Result);
      raise ETls.CreateFmt('The port %d of %s cannot be used: %s', [Port, Host, SysErrorMessage(Size)]);
    end;
    Size := SizeOf(Address);
    { The port is at the same place for IPv4 and IPv6. }
    if fpGetSockName(Result, @Address, @Size) = 0 then
      Port := Address[2] shl 8 or Address[3];
  finally
    freeaddrinfo(Info);
  end;
end;

{ False when the time is over }
function Await(Socket: Integer; Events: SmallInt; Limit: QWord): Boolean;
var
  Poll: tpollfd;
  Time: QWord;
  Count, Left: Integer;
begin
  repeat
    Time := GetTickCount64;
    Left := 0;
    if Time < Limit then
      if Limit - Time > 60000 then
        Left := 60000
      else
        Left := Limit - Time;
    Poll.fd := Socket;
    Poll.events := Events;
    Poll.revents := 0;
    Count := FpPoll(@Poll, 1, Left);
    if Count > 0 then Exit(True);
  until GetTickCount64 >= Limit;
  Result := False;
end;

function Open(const Address: string; Limit: QWord): Integer;
var
  Host, Reason: string;
  Port: Word;
  List, Info: PAddrInfo;
  Error: Integer;
  Size: TSockLen;
  Try_: QWord;
begin
  SplitAddress(Address, Host, Port);
  while True do
  begin
    List := LookUp(Host, Port, 0);
    try
      Info := List;
      while Info <> nil do
      begin
        Result := fpSocket(Info^.Family, SOCK_STREAM, 0);
        if Result < 0 then
          Error := SocketError
        else
        begin
          SetUp(Result);
          Error := 0;
          if fpConnect(Result, Info^.Addr, Info^.AddrLen) <> 0 then
            Error := SocketError;
          if Error = ESysEINPROGRESS then
          begin
            Try_ := GetTickCount64 + ConnectTime;
            if Try_ > Limit then
              Try_ := Limit;
            Error := ESysETIMEDOUT;
            Size := SizeOf(Error);
            if Await(Result, POLLOUT, Try_) then
              fpGetSockOpt(Result, SOL_SOCKET, SO_ERROR, @Error, @Size);
          end;
          if Error = 0 then Exit;
          FpClose(Result);
        end;
        Reason := SysErrorMessage(Error);
        Info := Info^.Next;
      end;
    finally
      freeaddrinfo(List);
    end;
    if (Error <> ESysECONNREFUSED) or (GetTickCount64 + RetryTime >= Limit) then
      raise ETlsClosed.CreateFmt('%s cannot be reached: %s. Its service may not run, or a firewall ' +
        'does not let the port in.', [Address, Reason]);
    Sleep(RetryTime);
  end;
end;

{ OpenSSL asks for the key here. No exception may get into it. }

function GiveClientKey(Ssl: Pointer; Hint: PAnsiChar; Identity: PAnsiChar; MaxIdentity: LongWord;
  Key: PByte; MaxKey: LongWord): LongWord; cdecl;
var
  Channel: TTlsChannel;
begin
  Channel := TTlsChannel(SSL_get_ex_data(Ssl, 0));
  if (Channel = nil) or (LongWord(Length(Channel.FName)) >= MaxIdentity) or (MaxKey < KeySize) then Exit(0);
  StrPCopy(Identity, Channel.FName);
  Move(Channel.FKey[1], Key^, KeySize);
  Result := KeySize;
end;

function FindServerKey(Ssl: Pointer; Identity: PAnsiChar; Key: PByte; MaxKey: LongWord): LongWord; cdecl;
var
  Channel: TTlsChannel;
  Found: RawByteString;
begin
  Result := 0;
  Channel := TTlsChannel(SSL_get_ex_data(Ssl, 0));
  if (Channel = nil) or (Identity = nil) or (MaxKey < KeySize) or (StrLen(Identity) > MaxName) then Exit;
  try
    if not Channel.FFindKey(StrPas(Identity), Found) or (Length(Found) <> KeySize) then Exit;
    Channel.FName := StrPas(Identity);
    Move(Found[1], Key^, KeySize);
    Result := KeySize;
  except
    Result := 0;
  end;
end;

{ TTlsChannel }

constructor TTlsChannel.Connect(const Address, Name: string; const Key: RawByteString; Limit: QWord);
begin
  inherited Create;
  FSocket := -1;
  if (Name = '') or (Length(Name) > MaxName) or (Length(Key) <> KeySize) then
    raise ETls.Create('The name or the key of this program is not possible.');
  FName := Name;
  FKey := Key;
  LoadTls;
  FSocket := Open(Address, Limit);
  Prepare(False);
  Greet(Limit);
end;

constructor TTlsChannel.Accept(ASocket: Integer; FindKey: TFindKey; Limit: QWord);
begin
  inherited Create;
  FSocket := ASocket;
  FFindKey := FindKey;
  LoadTls;
  SetUp(FSocket);
  Prepare(True);
  Greet(Limit);
end;

destructor TTlsChannel.Destroy;
begin
  if FSsl <> nil then
    SSL_free(FSsl);
  if FContext <> nil then
    SSL_CTX_free(FContext);
  if FSocket >= 0 then
    FpClose(FSocket);
  if FKey <> '' then
    FillChar(FKey[1], Length(FKey), 0);
  inherited Destroy;
end;

procedure TTlsChannel.Prepare(IsServer: Boolean);
begin
  FContext := SSL_CTX_new(TLS_method());
  if FContext = nil then
    raise ETls.Create('OpenSSL cannot begin.');
  { A key goes with SHA-256, and there are no other ways in: this side has no certificate, and
    believes none. A ticket would open the next connection without asking for the key. }
  if (SSL_CTX_ctrl(FContext, CTRL_SET_MIN_VERSION, TLS1_3, nil) <> 1) or
    (SSL_CTX_set_ciphersuites(FContext, 'TLS_AES_128_GCM_SHA256') <> 1) or
    (SSL_CTX_set_num_tickets(FContext, 0) <> 1) then
    raise ETls.Create('OpenSSL cannot do TLS 1.3.');
  if IsServer then
    SSL_CTX_set_psk_server_callback(FContext, FindServerKey)
  else
  begin
    SSL_CTX_set_verify(FContext, VERIFY_PEER, nil);
    SSL_CTX_set_psk_client_callback(FContext, GiveClientKey);
  end;
  FSsl := SSL_new(FContext);
  if FSsl = nil then
    raise ETls.Create('OpenSSL cannot begin.');
  SSL_set_ex_data(FSsl, 0, Self);
  { OpenSSL only sees memory. The sockets are read here, with their limits and without SIGPIPE. }
  FIn := BIO_new(BIO_s_mem());
  FOut := BIO_new(BIO_s_mem());
  SSL_set_bio(FSsl, FIn, FOut);
  if IsServer then
    SSL_set_accept_state(FSsl)
  else
    SSL_set_connect_state(FSsl);
end;

procedure TTlsChannel.Greet(Limit: QWord);
var
  Value, Error: Integer;
begin
  repeat
    ERR_clear_error;
    Value := SSL_do_handshake(FSsl);
    if Value = 1 then Break;
    Error := SSL_get_error(FSsl, Value);
    { Also what it says to the other side about an error }
    Flush(Limit);
    if Error <> WANT_READ then
      raise ETlsRefused.Create('The other side does not have the same key.');
    try
      Fill(Limit);
    except
      on ETlsClosed do
        raise ETlsSilent.Create('The other side has closed the connection. It may not know this key.');
    end;
  until False;
  Flush(Limit);
  { This is how OpenSSL says that the key was used, and nothing else. }
  if SSL_session_reused(FSsl) <> 1 then
    raise ETlsRefused.Create('The other side does not use the key.');
end;

procedure TTlsChannel.Flush(Limit: QWord);
var
  Buffer: array[0..Block - 1] of Byte;
  Count, At_, N: SizeInt;
begin
  while BIO_ctrl(FOut, CTRL_PENDING, 0, nil) > 0 do
  begin
    Count := BIO_read(FOut, @Buffer, SizeOf(Buffer));
    if Count <= 0 then Exit;
    At_ := 0;
    while At_ < Count do
    begin
      N := fpSend(FSocket, @Buffer[At_], Count - At_, SendFlags);
      if N > 0 then
        Inc(At_, N)
      else if (N < 0) and ((SocketError = ESysEAGAIN) or (SocketError = ESysEINTR)) then
      begin
        if not Await(FSocket, POLLOUT, Limit) then
          raise ETlsTimeout.Create('The other side takes nothing in time.');
      end
      else
        raise ETlsClosed.Create('The connection has ended.');
    end;
  end;
end;

procedure TTlsChannel.Fill(Limit: QWord);
var
  Buffer: array[0..Block - 1] of Byte;
  N: SizeInt;
begin
  repeat
    if not Await(FSocket, POLLIN, Limit) then
      raise ETlsTimeout.Create('The other side did not answer in time.');
    N := fpRecv(FSocket, @Buffer, SizeOf(Buffer), MSG_DONTWAIT);
    if (N < 0) and ((SocketError = ESysEAGAIN) or (SocketError = ESysEINTR)) then Continue;
    if N <= 0 then
      raise ETlsClosed.Create('The connection has ended.');
    if BIO_write(FIn, @Buffer, N) <> N then
      raise ETls.Create('OpenSSL has no memory.');
    Exit;
  until False;
end;

{ After SSL_read or SSL_write could not go on }
procedure TTlsChannel.Step(Value: Integer; Limit: QWord);
var
  Error: Integer;
begin
  Error := SSL_get_error(FSsl, Value);
  if (Error <> WANT_READ) and (Error <> WANT_WRITE) then
    raise ETlsClosed.Create('The connection has ended.');
  Flush(Limit);
  if Error = WANT_READ then
    Fill(Limit);
end;

procedure TTlsChannel.Send(P: PByte; Count: SizeInt; Limit: QWord);
var
  N, Value: Integer;
begin
  while Count > 0 do
  begin
    N := Block;
    if Count < N then
      N := Count;
    ERR_clear_error;
    Value := SSL_write(FSsl, P, N);
    if Value <= 0 then
      Step(Value, Limit)
    else
    begin
      Flush(Limit);
      Inc(P, Value);
      Dec(Count, Value);
    end;
  end;
end;

procedure TTlsChannel.Receive(P: PByte; Count: SizeInt; Limit: QWord);
var
  N, Value: Integer;
begin
  while Count > 0 do
  begin
    N := Block;
    if Count < N then
      N := Count;
    ERR_clear_error;
    Value := SSL_read(FSsl, P, N);
    if Value <= 0 then
      Step(Value, Limit)
    else
    begin
      Inc(P, Value);
      Dec(Count, Value);
    end;
  end;
end;

function TTlsChannel.Quiet: Boolean;
begin
  Result := not Wait(0);
end;

function TTlsChannel.Wait(Milliseconds: Integer): Boolean;
begin
  Result := (BIO_ctrl(FIn, CTRL_PENDING, 0, nil) > 0) or
    Await(FSocket, POLLIN, GetTickCount64 + QWord(Milliseconds));
end;

procedure TTlsChannel.Abort;
begin
  fpShutdown(FSocket, 2);
end;

initialization
  InitCriticalSection(Lock);

{ The section is not freed, because a thread may still use it. }
end.
