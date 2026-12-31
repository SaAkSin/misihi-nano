{ What the module Report calls in the program that runs it. The name ends with HostApi, so
  Misihi.Stubs makes OrdersHostStub for the module and OrdersHostServe for the program. }
unit OrdersHostApi;

interface

type
  TOrder = record
    Id: Int64;
    Item: string;
    Amount: Currency;
  end;

  TOrders = array of TOrder;

  IOrders = interface
    { The last orders of a customer, the newest first. Count is 1 to 1000. }
    function Find(CustomerId, Count: Integer): TOrders;
  end;

implementation

end.
