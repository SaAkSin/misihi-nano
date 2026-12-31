{ A module that asks the program outside for the orders of a customer. It knows neither the
  database nor any SQL. }
program Report;

uses
  Misihi.Module, ReportApi, ReportServe, OrdersHostApi, OrdersHostStub;

type
  TReportModule = class(TInterfacedObject, IReport)
  public
    function Total(CustomerId: Integer): TReport;
  end;

function TReportModule.Total(CustomerId: Integer): TReport;
var
  Order: TOrder;
begin
  Result.Count := 0;
  Result.Sum := 0;
  Result.Largest := 0;
  for Order in Orders.Find(CustomerId, 1000) do
  begin
    Inc(Result.Count);
    Result.Sum := Result.Sum + Order.Amount;
    if Order.Amount > Result.Largest then
      Result.Largest := Order.Amount;
  end;
end;

begin
  ProvideReport(TReportModule.Create);
  Serve;
end.
