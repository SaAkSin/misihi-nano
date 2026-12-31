{ Runs a module, and calls its functions.

  TMachine starts it as a virtual machine in QEMU. TModuleProcess starts the same file
  of an x86-64 module as a process of Linux, to look for errors in the module with the
  usual tools. src/Misihi.Module.pas describes the messages.

  A module serves one call at a time. An object belongs to one thread at a time. }
unit Misihi.Machine;

interface

uses
  SysUtils, Classes, Process, BaseUnix, Sockets, Misihi.Image;

type
  EModule = class(Exception);
  { The function of the module has raised an exception. The module goes on. }
  EModuleFailed = class(EModule);
  { The module has ended: a memory error, or no memory for the kernel }
  EModuleGone = class(EModule);
  { The module took too long, and was ended. }
  EModuleTimeout = class(EModule);

  { How much of a call is done, from 0 to 100. It comes in the thread of the call, only when the
    number grows, and only if the function of the module uses Report. An exception in it ends
    the module and leaves Call. }
  TModuleProgress = procedure(Percent: Integer) of object;
  { Gives a part of data that the module reads during the call, wherever it wants. Offset begins
    with 0, Count is up to 1 MB, and all of it has to come. It comes in the thread of the call,
    and an exception in it ends the module and leaves Call. }
  TModuleSource = function(Offset: Int64; Count: Integer): RawByteString of object;

  { Runs a function of this program for the module, and gives its answer, or False and the text of
    the error. Limit is when the call of the module ends. It comes in the thread of the call. }
  TModuleCallback = function(const Name: string; Token: QWord; const Data: RawByteString; Limit: QWord;
    out Answer: RawByteString): Boolean of object;

  TRunningModule = class
  private
    { Whether misihi.callbacks was called }
    FTakesCallbacks: Boolean;
    { Whether misihi.progress was called }
    FAsked: Boolean;
    FDirectory: string;
    FListener: Integer;
    FProcess: TProcess;
    FSocket: Integer;
    FCalls: Integer;
    function LogFile: string;
    procedure Await(Handle: Integer; Events: SmallInt; Limit: QWord);
    procedure Receive(P: PByte; Count: SizeInt; Limit: QWord);
    procedure Send(P: PByte; Count: SizeInt; Limit: QWord);
    procedure Gone;
    function Exchange(const Name: string; const Data: RawByteString; Limit: QWord;
      Progress: TModuleProgress; Source: TModuleSource = nil; SourceSize: Int64 = 0;
      Timeout: Integer = 0; Callback: TModuleCallback = nil): RawByteString;
  protected
    { Runs in the new process, before its program }
    procedure Forked(Sender: TObject); virtual;
    { What the module sees when this program ends in any way }
    procedure CloseChannel;
    property Directory: string read FDirectory;
    property Process: TProcess read FProcess;
  public
    constructor Create;
    destructor Destroy; override;
    { Raises EModuleFailed, EModuleGone or EModuleTimeout. After the last two only Free
      is of use. With a source the timeout begins again with each MB that the module reads, until
      it has read twice as much as there is. So it fits for sources of any size. }
    function Call(const Name: string; const Data: RawByteString = '';
      Timeout: Integer = 10000; Progress: TModuleProgress = nil;
      Source: TModuleSource = nil; SourceSize: Int64 = 0; Callback: TModuleCallback = nil): RawByteString;
    { Ends the module at once }
    procedure Stop;
    function Running: Boolean;
    function ProcessId: Integer;
    { How many calls there were }
    property Calls: Integer read FCalls;
    { From here on Calls begins at 0 again. }
    procedure ResetCalls;
    { What the module and the kernel have written }
    function Log: string;
  end;

  TMachine = class(TRunningModule)
  public
    { Memory in MB. An empty Accelerator means emulation, which works everywhere. 'kvm' is
      for Linux and 'hvf' for a Mac, both only for modules of the processor of the
      computer. 'auto' takes one of them if it works here, or else emulation. }
    constructor Create(const FileName: string; Memory: Integer = 128;
      const Accelerator: string = ''; StartTimeout: Integer = 10000);
  end;

  {$if defined(LINUX) and defined(CPUX86_64)}
  TModuleProcess = class(TRunningModule)
  private
    FModuleEnd: Integer;
  protected
    procedure Forked(Sender: TObject); override;
  public
    constructor Create(const FileName: string);
  end;
  {$endif}

const
  { The processor that modules can use directly here }
  HostCpu = {$ifdef CPUAARCH64}mcArm64{$else}mcX64{$endif};

implementation

uses
  DateUtils;

const
  MaxAnswer = 64 * 1024 * 1024;
  { What a module sends to a callback, with the name }
  MaxCallback = 1024 * 1024 + 1024;
  FD_CLOEXEC = 1;
  { What the kernel of a module takes for its random numbers }
  SeedSize = 32;
  {$ifdef DARWIN}
  MSG_DONTWAIT = $80;
  {$endif}
  {$ifdef LINUX}
  SendFlags = MSG_NOSIGNAL;
  {$else}
  SendFlags = 0;
  {$endif}

var
  Machines: LongInt;

procedure CloseHandle(var Handle: Integer);
begin
  if Handle >= 0 then
    FpClose(Handle);
  Handle := -1;
end;

procedure Private_(Handle: Integer);
{$ifdef DARWIN}
var
  On_: Integer;
{$endif}
begin
  { Programs that are started later do not get it. }
  FpFcntl(Handle, F_SETFD, FD_CLOEXEC);
  {$ifdef DARWIN}
  On_ := 1;
  fpSetSockOpt(Handle, SOL_SOCKET, SO_NOSIGPIPE, @On_, SizeOf(On_));
  {$endif}
end;

{ MISIHI_QEMU may name another one. An application of a Mac does not get the PATH of the
  shell. Red Hat and its relatives have only qemu-kvm, outside of PATH. }
function FindQemu(Cpu: TModuleCpu): string;
var
  Name, Dirs: string;
begin
  if Cpu = HostCpu then
  begin
    Result := GetEnvironmentVariable('MISIHI_QEMU');
    if Result <> '' then Exit;
  end;
  Name := 'qemu-system-' + CpuNames[Cpu];
  Dirs := GetEnvironmentVariable('PATH') + ':/opt/homebrew/bin:/usr/local/bin:/usr/bin';
  Result := FileSearch(Name, Dirs);
  if (Result = '') and (Cpu = HostCpu) then
    Result := FileSearch('qemu-kvm', Dirs + ':/usr/libexec');
  if Result = '' then
    raise EModule.CreateFmt('%s was not found. Install QEMU.', [Name]);
end;

{$ifdef DARWIN}
function sysctlbyname(Name: PAnsiChar; Old: Pointer; OldSize: PSizeUInt; New: Pointer;
  NewSize: SizeUInt): Integer; cdecl; external 'c';
{$endif}

function KvmWorks: Boolean;
begin
  Result := {$ifdef LINUX}FpAccess('/dev/kvm', R_OK or W_OK) = 0{$else}False{$endif};
end;

function BestAccelerator(Cpu: TModuleCpu; const Image: RawByteString): string;
{$ifdef DARWIN}
var
  Value: Integer;
  Size: SizeUInt;
{$endif}
begin
  Result := '';
  if Cpu <> HostCpu then Exit;
  {$ifdef DARWIN}
  Value := 0;
  Size := SizeOf(Value);
  if (sysctlbyname('kern.hv_support', @Value, @Size, nil, 0) = 0) and (Value = 1) then
    Result := 'hvf';
  {$else}
  { Nobody has tried KVM on ARM64. }
  if (Cpu = mcX64) and (KernelOf(Image) >= 2) and KvmWorks then
    Result := 'kvm';
  {$endif}
end;

{ TRunningModule }

constructor TRunningModule.Create;
begin
  inherited Create;
  FListener := -1;
  FSocket := -1;
  { The name of a socket may only have about 100 characters. }
  FDirectory := GetTempDir(False) + Format('misihi-%d-%d', [GetProcessID,
    InterlockedIncrement(Machines)]);
  { It must not be there: another user could have made it. }
  if FpMkdir(FDirectory, &700) <> 0 then
    raise EModule.CreateFmt('The directory %s cannot be made: %s',
      [FDirectory, SysErrorMessage(fpGetErrno)]);
  FProcess := TProcess.Create(nil);
  FProcess.OnForkEvent := Forked;
end;

{ The files of this program, such as the port of a server, are not for the machine: they
  would stay open for as long as it runs. }
procedure TRunningModule.Forked(Sender: TObject);
var
  I: Integer;
begin
  for I := 3 to 1023 do
    FpFcntl(I, F_SETFD, FD_CLOEXEC);
end;

destructor TRunningModule.Destroy;
begin
  Stop;
  FProcess.Free;
  if FDirectory <> '' then
  begin
    DeleteFile(LogFile);
    DeleteFile(FDirectory + '/channel');
    RemoveDir(FDirectory);
  end;
  inherited Destroy;
end;

function TRunningModule.LogFile: string;
begin
  Result := FDirectory + '/log';
end;

function TRunningModule.Log: string;
begin
  Result := '';
  if FileExists(LogFile) then
    Result := LoadBytes(LogFile);
end;

function TRunningModule.Running: Boolean;
begin
  Result := (FProcess <> nil) and FProcess.Running;
end;

function TRunningModule.ProcessId: Integer;
begin
  Result := FProcess.ProcessID;
end;

procedure TRunningModule.ResetCalls;
begin
  FCalls := 0;
end;

procedure TRunningModule.CloseChannel;
begin
  CloseHandle(FSocket);
end;

procedure TRunningModule.Stop;
begin
  CloseChannel;
  CloseHandle(FListener);
  if not Running then Exit;
  FpKill(FProcess.ProcessID, SIGKILL);
  FProcess.WaitOnExit;
end;

procedure TRunningModule.Gone;
var
  Text: string;
begin
  { It has closed the channel, and is about to end. }
  Stop;
  Text := Trim(Log);
  if Text = '' then
    Text := 'It has written nothing.';
  raise EModuleGone.Create('The module has ended. ' + Text);
end;

procedure TRunningModule.Await(Handle: Integer; Events: SmallInt; Limit: QWord);
var
  Poll: tpollfd;
  Time: QWord;
  Count: Integer;
begin
  repeat
    Time := GetTickCount64;
    if Time >= Limit then
    begin
      Stop;
      raise EModuleTimeout.Create('The module took too long, and was ended.');
    end;
    Poll.fd := Handle;
    Poll.events := Events;
    Poll.revents := 0;
    { Short: a module that cannot start never connects. }
    Time := Limit - Time;
    if Time > 100 then
      Time := 100;
    Count := FpPoll(@Poll, 1, Time);
    if (Count = 0) and not Running then
      Gone;
  until Count > 0;
end;

procedure TRunningModule.Receive(P: PByte; Count: SizeInt; Limit: QWord);
var
  N: SizeInt;
begin
  while Count > 0 do
  begin
    Await(FSocket, POLLIN, Limit);
    N := fpRecv(FSocket, P, Count, MSG_DONTWAIT);
    if (N < 0) and ((SocketError = ESysEAGAIN) or (SocketError = ESysEINTR)) then Continue;
    if N <= 0 then
      Gone;
    Inc(P, N);
    Dec(Count, N);
  end;
end;

procedure TRunningModule.Send(P: PByte; Count: SizeInt; Limit: QWord);
var
  N: SizeInt;
begin
  while Count > 0 do
  begin
    Await(FSocket, POLLOUT, Limit);
    N := fpSend(FSocket, P, Count, MSG_DONTWAIT or SendFlags);
    if (N < 0) and ((SocketError = ESysEAGAIN) or (SocketError = ESysEINTR)) then Continue;
    if N <= 0 then
      Gone;
    Inc(P, N);
    Dec(Count, N);
  end;
end;

function TRunningModule.Call(const Name: string; const Data: RawByteString;
  Timeout: Integer; Progress: TModuleProgress; Source: TModuleSource; SourceSize: Int64;
  Callback: TModuleCallback): RawByteString;
var
  Limit: QWord;
  Size: RawByteString;
begin
  if (Name = '') or (Length(Name) > 255) then
    raise EModule.Create('The name of a function has 1 to 255 bytes.');
  if Length(Data) > MaxAnswer - 256 then
    raise EModule.Create('The data for the module is too large.');
  if FSocket < 0 then
    raise EModuleGone.Create('The module has ended.');
  Inc(FCalls);
  Limit := GetTickCount64 + QWord(Timeout);
  if Assigned(Progress) and not FAsked then
  begin
    FAsked := True;
    try
      Exchange('misihi.progress', '', Limit, nil);
    except
      { A module from before this has no such function, and never reports. }
      on EModuleFailed do ;
    end;
  end;
  if Assigned(Callback) and not FTakesCallbacks then
  begin
    try
      Exchange('misihi.callbacks', #1, Limit, nil);
    except
      on EModuleFailed do
        raise EModuleFailed.Create('The module is too old for callbacks. Build it again.');
    end;
    FTakesCallbacks := True;
  end;
  if Assigned(Source) then
  begin
    SetLength(Size, 8);
    SourceSize := NtoLE(SourceSize);
    Move(SourceSize, Size[1], 8);
    SourceSize := LEtoN(SourceSize);
    try
      Exchange('misihi.source', Size, Limit, nil);
    except
      on EModuleFailed do
        raise EModuleFailed.Create('The module is too old to read from a source. Build it again.');
    end;
  end;
  Result := Exchange(Name, Data, Limit, Progress, Source, SourceSize, Timeout, Callback);
end;

function TRunningModule.Exchange(const Name: string; const Data: RawByteString; Limit: QWord;
  Progress: TModuleProgress; Source: TModuleSource; SourceSize: Int64; Timeout: Integer;
  Callback: TModuleCallback): RawByteString;
const
  MB = 1024 * 1024;
var
  Size, Count: LongWord;
  Status: Byte;
  Head: RawByteString;
  Last: Integer;
  Offset, Given: Int64;
  Token: QWord;

  procedure NoAnswer;
  begin
    Stop;
    raise EModuleGone.Create('The module has sent something that is no answer.');
  end;

  { Runs a callback. Its answer goes back with the token that the module has given. }
  procedure RunCallback;
  var
    Func: string;
    Reply: RawByteString;
    Error: Boolean;
  begin
    if (Size < 11) or (Size > MaxCallback) or not Assigned(Callback) then
      NoAnswer;
    Receive(@Token, 8, Limit);
    Receive(@Status, 1, Limit);
    if (Status = 0) or (Size - 10 < Status) then
      NoAnswer;
    SetLength(Func, Status);
    Receive(@Func[1], Status, Limit);
    SetLength(Head, Size - 10 - Status);
    if Head <> '' then
      Receive(@Head[1], Length(Head), Limit);
    try
      Error := not Callback(Func, LEtoN(Token), Head, Limit, Reply);
      if Length(Reply) > MaxAnswer - 9 then
        raise EModule.Create('The answer of a callback is too large.');
    except
      Stop;
      raise;
    end;
    SetLength(Head, 13);
    Size := NtoLE(LongWord(9 + Length(Reply)));
    Move(Size, Head[1], 4);
    Move(Token, Head[5], 8);
    Head[13] := AnsiChar(Ord(Error));
    Send(@Head[1], 13, Limit);
    if Reply <> '' then
      Send(@Reply[1], Length(Reply), Limit);
  end;

begin
  Size := NtoLE(LongWord(1 + Length(Name) + Length(Data)));
  SetLength(Head, 4);
  Move(Size, Head[1], 4);
  Head := Head + AnsiChar(Length(Name)) + Name;
  Send(@Head[1], Length(Head), Limit);
  if Data <> '' then
    Send(@Data[1], Length(Data), Limit);
  Last := -1;
  Given := 0;
  repeat
    Receive(@Size, 4, Limit);
    Size := LEtoN(Size);
    if (Size < 1) or (Size > MaxAnswer) then
      NoAnswer;
    Receive(@Status, 1, Limit);
    if Status = 3 then
    begin
      if (Size <> 13) or not Assigned(Source) then
        NoAnswer;
      Receive(@Offset, 8, Limit);
      Receive(@Count, 4, Limit);
      Offset := LEtoN(Offset);
      Count := LEtoN(Count);
      { The module may be in the hands of the file that it looks at. }
      if (Count < 1) or (Count > MB) or (Offset < 0) or (Offset > SourceSize - Count) then
        NoAnswer;
      try
        Head := Source(Offset, Count);
        if Length(Head) <> Count then
          raise EModule.Create('The source has not given what the module wants to read.');
      except
        Stop;
        raise;
      end;
      { The time that the source takes is not that of the module. }
      if (Given div MB <> (Given + Count) div MB) and (Given <= 2 * SourceSize) then
        Limit := GetTickCount64 + QWord(Timeout);
      Inc(Given, Count);
      Size := NtoLE(Count);
      Send(@Size, 4, Limit);
      Send(@Head[1], Count, Limit);
      Continue;
    end;
    if Status = 4 then
    begin
      RunCallback;
      Continue;
    end;
    if Status <> 2 then Break;
    if Size <> 2 then
      NoAnswer;
    Receive(@Status, 1, Limit);
    if not Assigned(Progress) or (Status > 100) or (Status <= Last) then Continue;
    Last := Status;
    try
      Progress(Last);
    except
      Stop;
      raise;
    end;
  until False;
  SetLength(Result, Size - 1);
  if Result <> '' then
    Receive(@Result[1], Length(Result), Limit);
  if Status <> 0 then
    raise EModuleFailed.Create(Result);
end;

{ TMachine }

{ From the operating system: nobody can guess it. }
function NewSeed: RawByteString;
var
  Stream: TFileStream;
begin
  SetLength(Result, SeedSize);
  Stream := TFileStream.Create('/dev/urandom', fmOpenRead or fmShareDenyNone);
  try
    Stream.ReadBuffer(Result[1], SeedSize);
  finally
    Stream.Free;
  end;
end;

constructor TMachine.Create(const FileName: string; Memory: Integer; const Accelerator: string;
  StartTimeout: Integer);
var
  Address: sockaddr_un;
  Cpu: TModuleCpu;
  Image: RawByteString;
  Path, Accel, Options: string;
  Seed: RawByteString;
  Pci: Boolean;

  procedure Add(const Values: array of string);
  var
    I: Integer;
  begin
    for I := 0 to High(Values) do
      Process.Parameters.Add(Values[I]);
  end;

begin
  inherited Create;
  Image := LoadBytes(FileName);
  Cpu := CpuOf(Image);
  Accel := Accelerator;
  if Accel = 'auto' then
    Accel := BestAccelerator(Cpu, Image)
  else if Accel = 'kvm' then
  begin
    if not KvmWorks then
      raise EModule.Create('KVM does not work here: this user cannot open /dev/kvm.');
    if (Cpu = mcX64) and (KernelOf(Image) < 2) then
      raise EModule.Create('The module is too old for KVM. Build it again.');
  end;
  Path := Directory + '/channel';
  if Length(Path) >= SizeOf(Address.sun_path) then
    raise EModule.CreateFmt('The path %s is too long for a socket.', [Path]);
  FillChar(Address, SizeOf(Address), 0);
  Address.sun_family := AF_UNIX;
  Move(Path[1], Address.sun_path, Length(Path));
  FListener := fpSocket(AF_UNIX, SOCK_STREAM, 0);
  if FListener < 0 then
    raise EModule.Create('There is no socket: ' + SysErrorMessage(SocketError));
  Private_(FListener);
  if (fpBind(FListener, @Address, SizeOf(Address)) <> 0) or (fpListen(FListener, 1) <> 0) then
    raise EModule.Create('The socket cannot be used: ' + SysErrorMessage(SocketError));

  Process.Executable := FindQemu(Cpu);
  { The QEMU of Red Hat has no microvm. A PC does the same, but its BIOS takes longer. }
  Pci := (Cpu = mcX64) and (ExtractFileName(Process.Executable) = 'qemu-kvm');
  if Pci then
  begin
    if KernelOf(Image) < 2 then
      raise EModule.Create('The module is too old for this QEMU. Build it again.');
    Add(['-no-user-config', '-M', 'q35']);
  end
  else if Cpu = mcX64 then
    Add(['-M', 'microvm,pic=off,pit=off,rtc=off,acpi=off'])
  else
    Add(['-M', 'virt']);
  if Accel = '' then
    Add(['-accel', 'tcg', '-cpu', 'max'])
  else
    Add(['-accel', Accel, '-cpu', 'host']);
  Options := 'misihi.time=' + IntToStr(DateTimeToUnix(LocalTimeToUniversal(Now)) * 1000);
  { Every user of this computer can see the options, so the seed itself goes over the channel. }
  Seed := '';
  if KernelOf(Image) >= 3 then
  begin
    Seed := NewSeed;
    Options := Options + ' misihi.seed=' + IntToStr(SeedSize);
  end;
  Add(['-m', IntToStr(Memory), '-kernel', ExpandFileName(FileName), '-append', Options,
    '-nodefaults', '-display', 'none', '-no-reboot',
    '-chardev', 'file,id=log,path=' + StringReplace(LogFile, ',', ',,', [rfReplaceAll]),
    '-serial', 'chardev:log',
    { QEMU connects to this program, so nobody has to try again and again. }
    '-chardev', 'socket,id=module,path=' + StringReplace(Path, ',', ',,', [rfReplaceAll])]);
  if Pci then
    Add(['-device', 'virtio-serial-pci,max_ports=2,disable-legacy=on'])
  else
    Add(['-global', 'virtio-mmio.force-legacy=false', '-device', 'virtio-serial-device,max_ports=2']);
  Add(['-device', 'virtserialport,chardev=module,nr=1']);
  Process.Execute;
  Await(FListener, POLLIN, GetTickCount64 + QWord(StartTimeout));
  FSocket := fpAccept(FListener, nil, nil);
  if FSocket < 0 then
    raise EModule.Create('QEMU did not connect: ' + SysErrorMessage(SocketError));
  Private_(FSocket);
  CloseHandle(FListener);
  if Seed <> '' then
    Send(@Seed[1], Length(Seed), GetTickCount64 + QWord(StartTimeout));
end;

{$if defined(LINUX) and defined(CPUX86_64)}

{ TModuleProcess }

constructor TModuleProcess.Create(const FileName: string);
var
  Pair: array[0..1] of Integer;
begin
  inherited Create;
  if CpuOf(LoadBytes(FileName)) <> mcX64 then
    raise EModule.Create('Only an x86-64 module runs as a process.');
  if fpSocketPair(AF_UNIX, SOCK_STREAM, 0, @Pair) <> 0 then
    raise EModule.Create('There is no socket: ' + SysErrorMessage(SocketError));
  FSocket := Pair[0];
  FModuleEnd := Pair[1];
  try
    Private_(FSocket);
    Private_(FModuleEnd);
    Process.Executable := ExpandFileName(FileName);
    Process.Execute;
  finally
    CloseHandle(FModuleEnd);
  end;
end;

{ In the new process: the channel of a module is file 3. }
procedure TModuleProcess.Forked(Sender: TObject);
begin
  inherited Forked(Sender);
  if FModuleEnd = 3 then
    FpFcntl(3, F_SETFD, 0)
  else
    FpDup2(FModuleEnd, 3);
end;

{$endif}

end.
