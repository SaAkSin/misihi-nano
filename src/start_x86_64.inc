var
  { For the clock of KVM, which wants 32 bytes in one page }
  ClockRoom: array[0..127] of Byte;

{ KVM leaves the counter of the real processor, and says how to make nanoseconds of it:
  ticks shl shift * mul shr 32. 0 without KVM }
function KvmTickRate: QWord;
var
  Values: array[0..3] of LongWord;
  Clock: PByte;
  Mul: LongWord;
  Shift: ShortInt;
  Rate: QWord;
begin
  CpuId(1, @Values[0]);
  if Values[2] shr 31 = 0 then Exit(0);
  CpuId($40000000, @Values[0]);
  if (Values[1] <> $4B4D564B) or (Values[2] <> $564B4D56) or (Values[3] <> $4D) then
    Exit(0);                                       { not KVMKVMKVM }
  CpuId($40000001, @Values[0]);
  if Values[0] and 8 = 0 then Die('KVM has no clock', Values[0]);
  Clock := PByte((PtrUInt(@ClockRoom[0]) + 63) and not QWord(63));
  WriteMsr($4B564D01, PtrUInt(Clock) or 1);
  ReadWriteBarrier;
  Mul := PD(Clock + 24)^;
  Shift := ShortInt(Clock[28]);
  WriteMsr($4B564D01, 0);
  if (Mul = 0) or (Shift > 31) or (Shift < -31) then Die('bad clock of KVM', Mul);
  Rate := (QWord(1000000000) shl 32) div Mul;
  if Shift < 0 then KvmTickRate := Rate shl -Shift
  else KvmTickRate := Rate shr Shift;
end;

{ Without KVM the counter has the rate of the computer that runs QEMU, and nobody says
  which. The timer of the local controller counts down every 128 ns. }

function TimerSteps: QWord;
begin
  TimerSteps := LongWord(TimerBase - Get32($FEE00390));
end;

procedure StartMeasuring;
begin
  TimerBase := Get32($FEE00390);
  TimerTicks := Ticks;
end;

procedure SetupClock;
begin
  TickHz := KvmTickRate;
  if TickHz <> 0 then Exit;
  Put32($FEE000F0, $1FF);
  Put32($FEE003E0, 10);                            { 128 ns }
  Put32($FEE00320, $30000);                        { again and again, no interrupt }
  Put32($FEE00380, $FFFFFFFF);
  Measuring := True;
  StartMeasuring;
  while TimerSteps < 7813 do ;                     { 1 ms, for a first idea }
  TickHz := (Ticks - TimerTicks) * 1000000000 div (TimerSteps * 128);
  if TickHz = 0 then Die('the counter stands still', 0);
end;

{ The first second gives a rate that stays right for days. }
procedure Measure;
var
  Seconds: QWord;
begin
  Seconds := (Ticks - TimerTicks) div TickHz;
  if Seconds = 0 then Exit;
  { The timer starts again after 549 seconds. }
  if Seconds > 500 then
  begin
    StartMeasuring;
    Exit;
  end;
  { Microseconds: ticks * 1000000000 would be too much after some seconds. }
  TickHz := (Ticks - TimerTicks) * 1000000 div (TimerSteps * 128 div 1000);
  Measuring := False;
end;

{ A console of virtio on PCI. The BIOS has given it its addresses. }
procedure FindPci;
var
  Slot: LongWord;

  function Config(Offset: LongWord): LongWord;
  begin
    Out32($CF8, $80000000 or Slot shl 11 or Offset and $FC);
    Config := In32($CFC) shr ((Offset and 3) * 8);
  end;

  function Place(Bar: LongWord; Offset: LongWord): QWord;
  var
    Low: LongWord;
  begin
    if Bar > 5 then Die('bad address of the console', Bar);
    Low := Config($10 + Bar * 4);
    if (Low and 1 <> 0) or (Low and not LongWord(15) = 0) then
      Die('bad address of the console', Low);
    Place := Low and not LongWord(15);
    if Low and 6 = 4 then Place := Place or QWord(Config($14 + Bar * 4)) shl 32;
    Place := Place + Offset;
  end;

var
  At, Left, Value: LongWord;
begin
  Slot := 0;
  while (Slot < 32) and (Config(0) <> $10431AF4) do Inc(Slot);
  if Slot = 32 then Exit;
  { The BIOS leaves the old timer on. }
  Out8($21, $FF);
  Out8($A1, $FF);
  At := Config($34) and $FC;
  Left := 48;
  while (At <> 0) and (Left > 0) do
  begin
    case Config(At) and $FF of
      9:
        case Config(At + 3) and $FF of
          1: Pci := Place(Config(At + 4) and $FF, Config(At + 8));
          2:
          begin
            PciNotify := Place(Config(At + 4) and $FF, Config(At + 8));
            PciStep := Config(At + 16);
          end;
        end;
      $11:
      begin
        PciTable := Place(Config(At + 4) and 7, Config(At + 4) and not LongWord(7));
        Value := Config(At) or $80000000;          { its own interrupts on }
        Out32($CF8, $80000000 or Slot shl 11 or At);
        Out32($CFC, Value);
      end;
    end;
    At := Config(At + 1) and $FC;
    Dec(Left);
  end;
  if (Pci = 0) or (PciNotify = 0) or (PciTable = 0) then Die('an old console', 0);
  Out32($CF8, $80000000 or Slot shl 11 or 4);
  Out32($CFC, $406);                               { memory, and it may write to it }
end;

{ PVH: struct hvm_start_info and its memory map }
procedure ReadMachine(Info: QWord);
var
  Map, I: QWord;
  P: PChar;
  Size, Addr: QWord;
begin
  if PD(Info)^ <> $336EC578 then Die('not started by PVH', PD(Info)^);
  CmdLine := PChar(PQ(Info + 24)^);
  Map := PQ(Info + 40)^;
  if (PD(Info + 4)^ < 1) or (Map = 0) then Die('no memory map', 0);
  for I := 1 to PD(Info + 48)^ do
  begin
    if (PD(Map + 16)^ = 1) and (PQ(Map)^ = $100000) then
      RamPages := (PQ(Map)^ + PQ(Map + 8)^) div PageSize;
    Inc(Map, 24);
  end;
  HeapPage := (PtrUInt(@ImageEnd) + PageSize - 1) div PageSize;
  SetupClock;
  { virtio_mmio.device=512@0xfeb00e00:12, once for each place }
  P := CmdLine;
  if P <> nil then
    while P^ <> #0 do
    begin
      if (P[0] = '@') and (P[1] = '0') and (P[2] = 'x') then
      begin
        Inc(P, 3);
        Addr := 0;
        while P^ in ['0'..'9', 'a'..'f'] do
        begin
          if P^ <= '9' then Addr := Addr shl 4 + Ord(P^) - 48
          else Addr := Addr shl 4 + Ord(P^) - 87;
          Inc(P);
        end;
        Size := 0;
        if P^ = ':' then Inc(P);
        while P^ in ['0'..'9'] do
        begin
          Size := Size * 10 + Ord(P^) - 48;
          Inc(P);
        end;
        if (Get32(Addr) = $74726976) and (Get32(Addr + RegDevice) = 3) then
        begin
          Dev := Addr;
          DevIrq := Size;
        end;
      end
      else Inc(P);
    end;
  if Dev = 0 then FindPci;
end;
