{ What an application calls in the module Report }
unit ReportApi;

interface

type
  TReport = record
    Count: Integer;
    Sum, Largest: Currency;
  end;

  IReport = interface
    { Of the last orders of a customer, 1000 at most }
    function Total(CustomerId: Integer): TReport;
  end;

implementation

end.
