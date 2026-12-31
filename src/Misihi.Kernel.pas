{ The kernel of misihi-nano. It answers the few Linux system calls that the run time
  library of Free Pascal makes, so that library needs no change.

  Nothing here may use the run time library: this code runs before it starts.
  Under Linux none of it runs, and the same file is an ordinary program. }
unit Misihi.Kernel;

{$mode objfpc}{$inline on}{$R-}{$Q-}{$S-}{$I-}

interface

implementation

{$ifdef CPUX86_64}{$L boot_x86_64.o}{$endif}
{$ifdef CPUAARCH64}{$L boot_aarch64.o}{$endif}

type
  TFrame = record
    Nr: Int64;
    A: array[0..5] of Int64;
  end;
  PFrame = ^TFrame;
  PQ = ^QWord;
  PD = ^LongWord;

const
  PageSize = 4096;
  MaxPages = 262144;          { 1 GB }
  StackSize = 1024 * 1024;
  ENOENT = -2; EBADF = -9; ENOMEM = -12; EINVAL = -22; ENOTTY = -25; ESPIPE = -29; ENOSYS = -38;
  Channel = 3;

{$ifdef CPUX86_64}
  NrRead = 0; NrWrite = 1; NrMmap = 9; NrMprotect = 10; NrMunmap = 11;
  NrSigaction = 13; NrSigprocmask = 14; NrIoctl = 16; NrNanosleep = 35; NrGetpid = 39;
  NrExit = 60; NrGettimeofday = 96; NrGetrlimit = 97; NrClockGettime = 228;
  NrExitGroup = 231; NrGetrandom = 318; NrLseek = 8; NrClose = 3; NrFstat = 5;
  NrPrlimit = 302; NrOpenat = 257; NrReadlinkat = 267;
  RamBase = 0;
  Shift = 0;
{$else}
  NrRead = 63; NrWrite = 64; NrMmap = 222; NrMprotect = 226; NrMunmap = 215;
  NrSigaction = 134; NrSigprocmask = 135; NrIoctl = 29; NrNanosleep = 101; NrGetpid = 172;
  NrExit = 93; NrGettimeofday = 169; NrGetrlimit = 163; NrClockGettime = 113;
  NrExitGroup = 94; NrGetrandom = 278; NrLseek = 62; NrClose = 57; NrFstat = 80;
  NrPrlimit = 261; NrOpenat = 56; NrReadlinkat = 78;
  RamBase = $40000000;
{$endif}

  { virtio-mmio }
  RegMagic = 0; RegVersion = 4; RegDevice = 8; RegDevFeatures = $10; RegDevSel = $14;
  RegDrvFeatures = $20; RegDrvSel = $24; RegQueueSel = $30; RegQueueNum = $38;
  RegQueueReady = $44; RegNotify = $50; RegIrq = $60; RegIrqAck = $64; RegStatus = $70;
  RegDesc = $80; RegAvail = $90; RegUsed = $A0;
  QueueSize = 16;

type
  TDesc = packed record
    Addr: QWord;
    Len: LongWord;
    Flags, Next: Word;
  end;
  { One page for each queue }
  TQueue = packed record
    Desc: array[0..QueueSize - 1] of TDesc;
    AvailFlags, AvailIdx: Word;
    AvailRing: array[0..QueueSize - 1] of Word;
    Pad: array[0..1023] of Byte;
    UsedFlags, UsedIdx: Word;
    UsedRing: array[0..QueueSize - 1] of packed record Id, Len: LongWord; end;
  end;
  PQueue = ^TQueue;

  TPhdr = packed record
    Kind, Flags: LongWord;
    Offset, VAddr, PAddr, FileSize, MemSize, Align: QWord;
  end;
  PPhdr = ^TPhdr;

var
  ImageStart: Byte; external name '__ehdr_start';
  ImageEnd: Byte; external name '_end';
  PageUsed: array[0..MaxPages - 1] of Byte;
  RamPages: LongInt;
  HeapPage: LongInt;         { the first page after the image }
  Root: PQ;
  Dev: QWord;                { the registers of the console }
  DevIrq: LongWord;
  Rx, Tx, CtlRx, CtlTx: PQueue;
  CtlSeen, CtlRxSeen: Word;
  HostGone: Boolean;         { the program that uses the module has closed the port }
  CtlMessage: PByte;
  RxBuf: PByte;
  RxSeen, TxSeen: Word;
  RxHave, RxAt, RxId: LongWord;
  EpochMs, StartTicks, TickHz: QWord;
  CmdLine: PChar;
  Unknown: array[0..511] of Boolean;

procedure Idle; external name 'misihi_idle';
procedure LoadMap(Table: PQ); external name 'misihi_load_map';
procedure FlushPage(Addr: QWord); external name 'misihi_flush_page';
function Ticks: QWord; external name 'misihi_ticks';
function RandomWord: QWord; external name 'misihi_random';
procedure PowerOff; external name 'misihi_off';
{$ifdef CPUX86_64}
procedure Out8(Port, Value: LongWord); external name 'misihi_out8';
function In8(Port: LongWord): LongWord; external name 'misihi_in8';
{$else}
function TickRate: QWord; external name 'misihi_tick_rate';
function PhdrCount: QWord; external name 'misihi_phdr_count';
{$endif}

{ Memory }

function Get32(Addr: QWord): LongWord;
begin
  Get32 := PD(Addr)^;
end;

procedure Put32(Addr: QWord; Value: LongWord);
begin
  PD(Addr)^ := Value;
end;

function Get16(P: PWord): Word;
begin
  Get16 := P^;
end;

procedure Copy(Source, Dest: PByte; Count: Int64);
begin
  while (Count >= 8) do
  begin
    PQ(Dest)^ := PQ(Source)^;
    Inc(Source, 8); Inc(Dest, 8); Dec(Count, 8);
  end;
  while Count > 0 do
  begin
    Dest^ := Source^;
    Inc(Source); Inc(Dest); Dec(Count);
  end;
end;

procedure Zero(Dest: PByte; Count: Int64);
begin
  while Count > 0 do
  begin
    PQ(Dest)^ := 0;
    Inc(Dest, 8); Dec(Count, 8);
  end;
end;

{ The log on the serial port }

procedure LogChar(C: Char);
begin
{$ifdef CPUX86_64}
  while In8($3FD) and $20 = 0 do ;
  Out8($3F8, Ord(C));
{$else}
  while Get32($09000018) and $20 <> 0 do ;
  Put32($09000000, Ord(C));
{$endif}
end;

procedure Log(P: PChar);
begin
  while P^ <> #0 do
  begin
    LogChar(P^);
    Inc(P);
  end;
end;

procedure LogHex(Value: QWord);
const
  Digits: array[0..15] of Char = '0123456789abcdef';
var
  I: LongInt;
begin
  Log('0x');
  I := 60;
  while (I > 0) and ((Value shr I) and 15 = 0) do Dec(I, 4);
  while I >= 0 do
  begin
    LogChar(Digits[(Value shr I) and 15]);
    Dec(I, 4);
  end;
end;

procedure Die(Why: PChar; Value: QWord);
begin
  Log('misihi: '); Log(Why); Log(' '); LogHex(Value); Log(#10);
  PowerOff;
  while True do ;
end;

{ Pages. All memory is mapped at its own address, except the image on ARM. }

function AllocPages(Count: LongInt): QWord;
var
  I, Run: LongInt;
begin
  Run := 0;
  for I := HeapPage to RamPages - 1 do
    if PageUsed[I] <> 0 then Run := 0
    else
    begin
      Inc(Run);
      if Run = Count then
      begin
        for Run := I - Count + 1 to I do PageUsed[Run] := 1;
        AllocPages := RamBase + QWord(I - Count + 1) * PageSize;
        Exit;
      end;
    end;
  AllocPages := 0;
end;

type
  TAccess = (acNone, acRead, acWrite, acExec, acDevice);

function Entry(Addr: QWord; Access: TAccess): QWord;
begin
{$ifdef CPUX86_64}
  case Access of
    acRead: Entry := Addr or 1 or QWord($8000000000000000);
    acWrite: Entry := Addr or 3 or QWord($8000000000000000);
    acExec: Entry := Addr or 1;
    acDevice: Entry := Addr or $1B or QWord($8000000000000000);
  else
    Entry := 0;
  end;
{$else}
  { valid, page, access flag, inner shareable; the type 1 is memory, 0 a device }
  case Access of
    acRead: Entry := Addr or $787 or QWord($0060000000000000);
    acWrite: Entry := Addr or $707 or QWord($0060000000000000);
    acExec: Entry := Addr or $787 or QWord($0040000000000000);
    acDevice: Entry := Addr or $403 or QWord($0060000000000000);
  else
    Entry := 0;
  end;
{$endif}
end;

procedure MapPage(Virt, Phys: QWord; Access: TAccess);
var
  Table: PQ;
  Level: LongInt;
  Next: QWord;
begin
  Table := Root;
{$ifdef CPUX86_64}
  Level := 39;
{$else}
  Level := 30;
{$endif}
  while Level > 12 do
  begin
    Inc(Table, (Virt shr Level) and 511);
    if Table^ = 0 then
    begin
      Next := AllocPages(1);
      if Next = 0 then Die('no memory for page tables', 0);
      Zero(PByte(Next), PageSize);
      Table^ := Next or 3;
    end;
    Table := PQ(Table^ and QWord($0000FFFFFFFFF000));
    Dec(Level, 9);
  end;
  Inc(Table, (Virt shr 12) and 511);
  Table^ := Entry(Phys, Access);
end;

procedure MapRange(Virt, Phys, Size: QWord; Access: TAccess);
var
  Done: QWord;
begin
  Done := 0;
  while Done < Size do
  begin
    MapPage(Virt + Done, Phys + Done, Access);
    Inc(Done, PageSize);
  end;
end;

{ Where the loader has put an address of the image }
function PhysOf(Virt: QWord): QWord; external name 'misihi_phys_of';
{$ifdef CPUX86_64}
function SamePhys(Virt: QWord): QWord; public name 'misihi_phys_of';
begin
  SamePhys := Virt;
end;
{$endif}

{ Code can only run, constants can only be read, and address 0 leads nowhere. }
procedure MapAll;
var
  P: PPhdr;
  I, Count: LongInt;
  First, Last: QWord;
  Access: TAccess;
begin
  Root := PQ(AllocPages(1));
  Zero(PByte(Root), PageSize);
{$ifdef CPUX86_64}
  MapRange(PageSize, PageSize, $400000 - PageSize, acWrite);
  Count := PWord(@ImageStart + 56)^;
{$else}
  Count := PhdrCount;
{$endif}
  P := PPhdr(@ImageStart + 64);
  for I := 1 to Count do
  begin
    if P^.Kind = 1 then
    begin
      if P^.Flags and 1 <> 0 then Access := acExec
      else if P^.Flags and 2 <> 0 then Access := acWrite
      else Access := acRead;
      First := P^.VAddr and not QWord(PageSize - 1);
      Last := P^.VAddr + P^.MemSize;
      MapRange(First, PhysOf(First), Last - First, Access);
    end;
    Inc(P);
  end;
{$ifdef CPUX86_64}
  MapRange($FEB00000, $FEB00000, $10000, acDevice);
  MapRange($FEC00000, $FEC00000, PageSize, acDevice);
  MapRange($FEE00000, $FEE00000, PageSize, acDevice);
{$else}
  MapRange($08000000, $08000000, $20000, acDevice);
  MapRange($09000000, $09000000, PageSize, acDevice);
  MapRange($0A000000, $0A000000, $4000, acDevice);
{$endif}
  { The tables themselves need tables: map all pages that can ever hold one.
    A page of the heap becomes visible when mmap gives it out. }
  MapRange(RamBase + QWord(HeapPage) * PageSize, RamBase + QWord(HeapPage) * PageSize,
    QWord(RamPages - HeapPage) * PageSize, acWrite);
  LoadMap(Root);
end;

{ The port of the module is port 1 of a virtio console: queue 4 receives and queue 5
  sends. A plain console on port 0 would lose bytes when the host reads slowly. }

procedure SetupQueue(Index: LongWord; Q: PQueue);
begin
  Put32(Dev + RegQueueSel, Index);
  Put32(Dev + RegQueueNum, QueueSize);
  Put32(Dev + RegDesc, LongWord(PtrUInt(Q)));
  Put32(Dev + RegDesc + 4, PtrUInt(Q) shr 32);
  Put32(Dev + RegAvail, LongWord(PtrUInt(@Q^.AvailFlags)));
  Put32(Dev + RegAvail + 4, PtrUInt(@Q^.AvailFlags) shr 32);
  Put32(Dev + RegUsed, LongWord(PtrUInt(@Q^.UsedFlags)));
  Put32(Dev + RegUsed + 4, PtrUInt(@Q^.UsedFlags) shr 32);
  Put32(Dev + RegQueueReady, 1);
end;

procedure Offer(Q: PQueue; Id: Word);
begin
  Q^.AvailRing[Q^.AvailIdx and (QueueSize - 1)] := Id;
  ReadWriteBarrier;
  Q^.AvailIdx := Q^.AvailIdx + 1;
  ReadWriteBarrier;
end;

procedure SetupInterrupt;
{$ifdef CPUX86_64}
begin
  Put32($FEE000F0, $1FF);                         { the local controller on }
  Put32($FEC00000, $10 + DevIrq * 2 + 1);
  Put32($FEC00010, 0);
  Put32($FEC00000, $10 + DevIrq * 2);
  Put32($FEC00010, $40);                          { edge, vector 64 }
end;
{$else}
begin
  { Masked at the processor: a pending interrupt still ends WFI. }
  Put32($08000000, 1);
  Put32($08000100 + (DevIrq div 32) * 4, LongWord(1) shl (DevIrq and 31));
  PByte($08000800 + DevIrq)^ := 1;
  Put32($08010004, $FF);
  Put32($08010000, 1);
end;
{$endif}

procedure Control(Port: LongWord; Event, Value: Word);
begin
  PD(CtlMessage)^ := Port;
  PWord(CtlMessage + 4)^ := Event;
  PWord(CtlMessage + 6)^ := Value;
  CtlTx^.Desc[0].Addr := PtrUInt(CtlMessage);
  CtlTx^.Desc[0].Len := 8;
  Offer(CtlTx, 0);
  Put32(Dev + RegNotify, 3);
  Inc(CtlSeen);
  while Get16(@CtlTx^.UsedIdx) <> CtlSeen do ;
end;

procedure SetupConsole;
var
  I: LongInt;
begin
  if Dev = 0 then begin Log(CmdLine); Die(' no virtio console', 0); end;
  if Get32(Dev + RegVersion) <> 2 then Die('virtio-mmio version', Get32(Dev + RegVersion));
  Put32(Dev + RegStatus, 0);
  Put32(Dev + RegStatus, 1);
  Put32(Dev + RegStatus, 3);
  Put32(Dev + RegDevSel, 1);
  if Get32(Dev + RegDevFeatures) and 1 = 0 then Die('virtio without VERSION_1', 0);
  Put32(Dev + RegDevSel, 0);
  if Get32(Dev + RegDevFeatures) and 2 = 0 then Die('the console has a single port', 0);
  Put32(Dev + RegDrvSel, 0);
  Put32(Dev + RegDrvFeatures, 2);
  Put32(Dev + RegDrvSel, 1);
  Put32(Dev + RegDrvFeatures, 1);
  Put32(Dev + RegStatus, 11);
  if Get32(Dev + RegStatus) and 8 = 0 then Die('virtio features refused', 0);
  Rx := PQueue(AllocPages(1)); Zero(PByte(Rx), PageSize);
  Tx := PQueue(AllocPages(1)); Zero(PByte(Tx), PageSize);
  RxBuf := PByte(AllocPages(QueueSize * 4));
  CtlRx := PQueue(AllocPages(1)); Zero(PByte(CtlRx), PageSize);
  CtlTx := PQueue(AllocPages(1)); Zero(PByte(CtlTx), PageSize);
  CtlMessage := PByte(AllocPages(1));
  SetupQueue(2, CtlRx);
  SetupQueue(3, CtlTx);
  SetupQueue(4, Rx);
  SetupQueue(5, Tx);
  Tx^.AvailFlags := 1;
  CtlTx^.AvailFlags := 1;
  SetupInterrupt;
  Put32(Dev + RegStatus, 15);
  for I := 0 to QueueSize - 1 do
  begin
    Rx^.Desc[I].Addr := PtrUInt(RxBuf) + QWord(I) * 16384;
    Rx^.Desc[I].Len := 16384;
    Rx^.Desc[I].Flags := 2;
    Offer(Rx, I);
  end;
  for I := 0 to QueueSize - 1 do
  begin
    CtlRx^.Desc[I].Addr := PtrUInt(CtlMessage) + 64 + I * 64;
    CtlRx^.Desc[I].Len := 64;
    CtlRx^.Desc[I].Flags := 2;
    Offer(CtlRx, I);
  end;
  Put32(Dev + RegNotify, 2);
  Control($FFFFFFFF, 0, 1);       { the device is ready }
  Control(1, 3, 1);               { the port is ready }
  Put32(Dev + RegNotify, 4);
  Control(1, 6, 1);               { the port is open }
end;

{ The host says that it has opened or closed the port. }
procedure ReadControl;
var
  Id: LongWord;
  Message: PByte;
begin
  while Get16(@CtlRx^.UsedIdx) <> CtlRxSeen do
  begin
    ReadWriteBarrier;
    Id := CtlRx^.UsedRing[CtlRxSeen and (QueueSize - 1)].Id;
    if Id >= QueueSize then Die('bad answer of the console', Id);
    Message := CtlMessage + 64 + Id * 64;
    if (PD(Message)^ = 1) and (PWord(Message + 4)^ = 6) then
      HostGone := PWord(Message + 6)^ = 0;
    Inc(CtlRxSeen);
    Offer(CtlRx, Id);
    Put32(Dev + RegNotify, 2);
  end;
end;

{ 0 when the host has closed the port: the module ends then. }
function Receive(Dest: PByte; Count: Int64): Int64;
var
  N: Int64;
begin
  if Count <= 0 then Exit(0);
  while RxHave = 0 do
  begin
    if Get16(@Rx^.UsedIdx) <> RxSeen then
    begin
      ReadWriteBarrier;
      RxId := Rx^.UsedRing[RxSeen and (QueueSize - 1)].Id;
      RxHave := Rx^.UsedRing[RxSeen and (QueueSize - 1)].Len;
      if (RxId >= QueueSize) or (RxHave > 16384) then Die('bad answer of the console', RxId);
      Inc(RxSeen);
      RxAt := 0;
      Continue;
    end;
    if HostGone then Exit(0);
{$ifndef CPUX86_64}
    Put32(Dev + RegIrqAck, Get32(Dev + RegIrq));
    if Get16(@Rx^.UsedIdx) <> RxSeen then Continue;
{$endif}
    if Get16(@CtlRx^.UsedIdx) <> CtlRxSeen then
    begin
      ReadControl;
      Continue;
    end;
    Idle;
  end;
  N := RxHave;
  if N > Count then N := Count;
  Copy(RxBuf + RxId * 16384 + RxAt, Dest, N);
  Inc(RxAt, N);
  Dec(RxHave, N);
  if RxHave = 0 then
  begin
    Offer(Rx, RxId);
    Put32(Dev + RegNotify, 4);
  end;
  Receive := N;
end;

function Send(Source: PByte; Count: Int64): Int64;
begin
  if Count <= 0 then Exit(0);
  if Count > 1 shl 20 then Count := 1 shl 20;
  { The device has to find the bytes: pages of the image move on ARM. }
  if PtrUInt(Source) < RamBase then
    if Count > PageSize - (PtrUInt(Source) and (PageSize - 1)) then
      Count := PageSize - (PtrUInt(Source) and (PageSize - 1));
  Tx^.Desc[0].Addr := PhysOf(PtrUInt(Source));
  Tx^.Desc[0].Len := Count;
  Tx^.Desc[0].Flags := 0;
  Offer(Tx, 0);
  Put32(Dev + RegNotify, 5);
  Inc(TxSeen);
  while Get16(@Tx^.UsedIdx) <> TxSeen do ;
  Send := Count;
end;

{ Time }

function NowNs: QWord;
var
  T: QWord;
begin
  T := Ticks - StartTicks;
  NowNs := (T div TickHz) * 1000000000 + (T mod TickHz) * 1000000000 div TickHz;
end;

{ System calls }

function MMap(Size, Prot: QWord): Int64;
var
  Pages: LongInt;
  At: QWord;
begin
  if (Size = 0) or (Size > QWord(MaxPages) * PageSize) then Exit(EINVAL);
  if Prot and 4 <> 0 then Exit(-13);
  Pages := (Size + PageSize - 1) div PageSize;
  At := AllocPages(Pages);
  if At = 0 then Exit(ENOMEM);
  { A page that was given back leads nowhere until now. }
  while Pages > 0 do
  begin
    Dec(Pages);
    MapPage(At + QWord(Pages) * PageSize, At + QWord(Pages) * PageSize, acWrite);
    FlushPage(At + QWord(Pages) * PageSize);
    Zero(PByte(At + QWord(Pages) * PageSize), PageSize);
  end;
  MMap := At;
end;

function MUnmap(Addr, Size: QWord): Int64;
var
  I: LongInt;
begin
  if (Addr and (PageSize - 1) <> 0) or (Addr < RamBase + QWord(HeapPage) * PageSize) or
    (Addr + Size > RamBase + QWord(RamPages) * PageSize) then Exit(EINVAL);
  while Size > 0 do
  begin
    I := (Addr - RamBase) div PageSize;
    MapPage(Addr, Addr, acNone);
    FlushPage(Addr);
    PageUsed[I] := 0;
    Inc(Addr, PageSize);
    if Size < PageSize then Size := 0 else Dec(Size, PageSize);
  end;
  MUnmap := 0;
end;

function Syscall(F: PFrame): Int64; public name 'misihi_syscall';
var
  I: Int64;
  T: QWord;
begin
  Syscall := 0;
  case F^.Nr of
    NrRead:
      if F^.A[0] = Channel then Syscall := Receive(PByte(F^.A[1]), F^.A[2])
      else if F^.A[0] <> 0 then Syscall := EBADF;
    NrWrite:
      if F^.A[0] = Channel then Syscall := Send(PByte(F^.A[1]), F^.A[2])
      else if (F^.A[0] = 1) or (F^.A[0] = 2) then
      begin
        for I := 0 to F^.A[2] - 1 do LogChar(PChar(F^.A[1])[I]);
        Syscall := F^.A[2];
      end
      else Syscall := EBADF;
    NrMmap:
      if F^.A[3] and $20 = 0 then Syscall := ENOSYS
      else Syscall := MMap(F^.A[1], F^.A[2]);
    NrMunmap: Syscall := MUnmap(F^.A[0], F^.A[1]);
    NrMprotect, NrSigaction, NrSigprocmask, NrClose: ;
    NrIoctl: Syscall := ENOTTY;
    NrLseek: Syscall := ESPIPE;
    NrFstat: Syscall := EBADF;
{$ifdef CPUX86_64}
    201: Syscall := (EpochMs + NowNs div 1000000) div 1000;     { time }
{$endif}
    NrGetpid: Syscall := 1;
    NrGetrlimit, NrPrlimit:
      begin
        if F^.Nr = NrPrlimit then T := F^.A[3] else T := F^.A[1];
        if T <> 0 then
        begin
          PQ(T)^ := StackSize;
          PQ(T + 8)^ := StackSize;
        end;
      end;
    NrClockGettime, NrGettimeofday:
      begin
        T := NowNs;
        if (F^.Nr = NrGettimeofday) or (F^.A[0] = 0) then Inc(T, EpochMs * 1000000);
        if F^.Nr = NrGettimeofday then
        begin
          PQ(F^.A[0])^ := T div 1000000000;
          PQ(F^.A[0] + 8)^ := T mod 1000000000 div 1000;
        end
        else
        begin
          PQ(F^.A[1])^ := T div 1000000000;
          PQ(F^.A[1] + 8)^ := T mod 1000000000;
        end;
      end;
    NrNanosleep:
      begin
        T := NowNs + PQ(F^.A[0])^ * 1000000000 + PQ(F^.A[0] + 8)^;
        while NowNs < T do ;
      end;
    NrGetrandom:
      begin
        for I := 0 to F^.A[1] - 1 do
        begin
          if I and 7 = 0 then
          begin
            T := RandomWord;
            if T = 0 then Exit(ENOSYS);
          end;
          PByte(F^.A[0])[I] := Byte(T);
          T := T shr 8;
        end;
        Syscall := F^.A[1];
      end;
    NrExit, NrExitGroup:
      begin
        Log('misihi: the module ended with '); LogHex(F^.A[0]); Log(#10);
        PowerOff;
      end;
{$ifdef CPUX86_64}
    2, 4, 6, 21, 89,            { open, stat, lstat, access, readlink }
{$endif}
    NrOpenat, NrReadlinkat{$ifndef CPUX86_64}, 79{$endif}: Syscall := ENOENT;
  else
    if (F^.Nr >= 0) and (F^.Nr <= High(Unknown)) and not Unknown[F^.Nr] then
    begin
      Unknown[F^.Nr] := True;
      Log('misihi: no system call '); LogHex(F^.Nr); Log(#10);
    end;
    Syscall := ENOSYS;
  end;
end;

procedure Trap(Vector, Code, Address, Fault: QWord); public name 'misihi_trap';
begin
{$ifdef CPUX86_64}
  if Vector = $40 then
  begin
    Put32(Dev + RegIrqAck, Get32(Dev + RegIrq));
    Put32($FEE000B0, 0);
    Exit;
  end;
  if Vector = $FF then Exit;
{$endif}
  Log('misihi: fault '); LogHex(Vector); Log(' code '); LogHex(Code);
  Log(' at '); LogHex(Address); Log(' address '); LogHex(Fault); Log(#10);
  PowerOff;
end;

{ Start }

function Option(Name: PChar; Default: QWord): QWord;
var
  P, N: PChar;
begin
  Option := Default;
  if CmdLine = nil then Exit;
  P := CmdLine;
  while P^ <> #0 do
  begin
    N := Name;
    while (N^ <> #0) and (P^ = N^) do begin Inc(P); Inc(N); end;
    if N^ = #0 then
    begin
      Option := 0;
      while P^ in ['0'..'9'] do
      begin
        Option := Option * 10 + Ord(P^) - 48;
        Inc(P);
      end;
      Exit;
    end;
    while (P^ <> #0) and (P^ <> ' ') do Inc(P);
    while P^ = ' ' do Inc(P);
  end;
end;

{$ifdef CPUX86_64}
{$I start_x86_64.inc}
{$else}
{$I start_aarch64.inc}
{$endif}

function Start(Info: QWord): QWord; public name 'misihi_start';
var
  Top: QWord;
  I: LongInt;
begin
  ReadMachine(Info);
  if RamPages > MaxPages then RamPages := MaxPages;
  if RamPages <= HeapPage + 512 then Die('too little memory', RamPages);
  EpochMs := Option('misihi.time=', 0);
  StartTicks := Ticks;
  MapAll;
  SetupConsole;
  { The stack, with a page below it that leads nowhere }
  Top := AllocPages(StackSize div PageSize + 1);
  MapPage(Top, Top, acNone);
  FlushPage(Top);
  Inc(Top, StackSize + PageSize);
  { argc, argv, envp, auxv }
  Dec(Top, 16 * 8);
  for I := 0 to 15 do PQ(Top)[I] := 0;
  PQ(Top)[0] := 1;
  PQ(Top)[1] := PtrUInt(PChar('module'));
  Start := Top;
end;

end.
