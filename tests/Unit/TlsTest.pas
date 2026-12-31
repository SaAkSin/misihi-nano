unit TlsTest;

interface

uses
  SysUtils, TestFramework, Misihi.Tls;

type
  TTlsTest = class(TTestCase)
  published
    procedure TestKeys;
    procedure TestAddresses;
  end;

implementation

procedure TTlsTest.TestKeys;
var
  Text: string;
begin
  Text := NewKey;
  CheckEquals(64, Length(Text));
  CheckEquals(32, Length(KeyOf(Text)));
  Check(NewKey <> Text);
  CheckEquals(#$0a#$ff, Copy(KeyOf('0aFF' + StringOfChar('0', 60)), 1, 2));
  for Text in ['', '00', StringOfChar('g', 64), StringOfChar('0', 66), '-1' + StringOfChar('0', 62)] do
    try
      KeyOf(Text);
      Fail('It took ' + Text);
    except
      on E: ETls do ;
    end;
end;

procedure TTlsTest.TestAddresses;
var
  Host, Text: string;
  Port: Word;
begin
  SplitAddress('192.168.0.10:7707', Host, Port);
  CheckEquals('192.168.0.10', Host);
  CheckEquals(7707, Port);
  SplitAddress('[fd7a::1]:80', Host, Port);
  CheckEquals('fd7a::1', Host);
  CheckEquals(80, Port);
  for Text in ['', 'pc4', ':7707', 'pc4:', 'pc4:0', 'pc4:70000', 'fd7a::1:80', 'pc4:x'] do
    try
      SplitAddress(Text, Host, Port);
      Fail('It took ' + Text);
    except
      on E: ETls do ;
    end;
end;

initialization
  RegisterTest('Unit', TTlsTest.Suite);
end.
