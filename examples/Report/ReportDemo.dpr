{ An application that calls the module Report, and answers its callbacks from a small database.
  scripts/build.sh puts it next to the module. Usage: ReportDemo [<customer>] }
program ReportDemo;

{$APPTYPE CONSOLE}

uses
  cthreads, SysUtils, Misihi.Callbacks, ReportApi, ReportStub, OrdersHostServe, OrdersDb;

var
  FileName: string;
  Answer: TReport;
begin
  try
    FileName := ExtractFilePath(ParamStr(0)) + 'orders.sqlite';
    MakeSample(FileName);
    { All that a module can do here: before the first call }
    ProvideOrders(TOrdersDb.Create(FileName));
    LimitCallback('IOrders.Find', 2000);
    AddCallbackInterceptor(TCallbackLog.Create);

    Answer := Report.Total(StrToIntDef(ParamStr(1), 17));
    WriteLn(Format('%d orders, %.2f together, %.2f at most', [Answer.Count, Answer.Sum, Answer.Largest]));
  except
    on E: Exception do
    begin
      WriteLn(StdErr, E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
