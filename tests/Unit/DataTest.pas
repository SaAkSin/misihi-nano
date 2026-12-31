unit DataTest;

interface

uses
  SysUtils, TestFramework, Misihi.Data;

type
  TDataTest = class(TTestCase)
  published
    procedure TestBytes;
    procedure TestIdentity;
    procedure TestNothingBeyondTheEnd;
    procedure TestNothingIsLeft;
  end;

implementation

{ Other versions of this package have to read the same. }
procedure TDataTest.TestBytes;
var
  Data: TDataWriter;
begin
  Data.Start($0102030405060708);
  Data.PutByte(255);
  Data.PutWord($1234);
  Data.PutLong(LongWord(Integer(-2)));
  Data.PutText('ab');
  Data.PutBoolean(True);
  Data.PutDouble(1);
  Check(Data.Take = #8#7#6#5#4#3#2#1#$FF#$34#$12#$FE#$FF#$FF#$FF#2#0#0#0'ab'#1#0#0#0#0#0#0#$F0#$3F, 'the format');
  CheckEquals(0, Length(Data.Take), 'empty again');
end;

procedure TDataTest.TestIdentity;
var
  Data: TDataWriter;
  Reader: TDataReader;
  Text: string;

  function Refused(const Bytes: RawByteString): Boolean;
  begin
    Result := False;
    try
      Reader.Start(Bytes, 8);
    except
      on EModuleInterface do Result := True;
    end;
  end;

begin
  Data.Start(7);
  Text := Data.Take;
  Check(Refused(Text), 'another one');
  Check(Refused(''), 'none');
  Check(Refused('1234567'), 'a part');
  Reader.Start(Text, 7);
  Reader.Done;
end;

procedure TDataTest.TestNothingBeyondTheEnd;
var
  Reader: TDataReader;
  I: Integer;
  Failed: Boolean;
begin
  for I := 0 to 7 do
  begin
    Failed := False;
    try
      case I of
        0: begin Reader.Start(''); Reader.GetByte; end;
        1: begin Reader.Start('123'); Reader.GetLong; end;
        2: begin Reader.Start('1234567'); Reader.GetDouble; end;
        { Counts that are larger than what follows }
        3: begin Reader.Start(#5#0#0#0'1234'); Reader.GetText; end;
        4: begin Reader.Start(#$FF#$FF#$FF#$FF'1234'); Reader.GetBytes; end;
        5: begin Reader.Start(#2#0#0#0'1'); Reader.GetCount; end;
        6: begin Reader.Start(#3); Reader.GetIndex(3); end;
        7: begin Reader.Start(#2); Reader.GetBoolean; end;
      end;
    except
      on EModuleData do Failed := True;
    end;
    Check(Failed, IntToStr(I));
  end;
end;

procedure TDataTest.TestNothingIsLeft;
var
  Reader: TDataReader;
begin
  Reader.Start('12');
  Reader.GetByte;
  try
    Reader.Done;
  except
    on EModuleData do Exit;
  end;
  Fail('A byte is left.');
end;

initialization
  RegisterTest(TDataTest.Suite);
end.
