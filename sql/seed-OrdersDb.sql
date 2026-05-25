-- Seed OrdersDb (200 synthetic orders, 1-4 lines each, last 90 days)
-- OrdersDb references CustomerId from SalesDb logically, but no cross-DB FK is enforced.
-- We use the IDs we know we seeded into SalesDb's Customers table (5 customers).
DELETE FROM dbo.OrderLines;
DELETE FROM dbo.Orders;
DBCC CHECKIDENT ('dbo.Orders', RESEED, 0) WITH NO_INFOMSGS;

-- SalesDb.dbo.Customers IDs after seed: range starts at the MIN Id there.
-- Since this is a logical reference (no FK), we just use 1-5 by convention,
-- matching the customer seed. If you change the SalesDb seed range, update this.
DECLARE @i INT = 0;
WHILE @i < 200
BEGIN
    DECLARE @cust INT = ((@i * 7) % 5) + 1;  -- valid because SalesDb Customers Id 1..5
    DECLARE @when DATETIME2 = DATEADD(DAY, -(ABS(CHECKSUM(NEWID())) % 90), SYSUTCDATETIME());
    INSERT INTO dbo.Orders (CustomerId, OrderDate, Status, TotalUsd)
    VALUES (@cust, @when, CHOOSE(((@i % 3) + 1), 'New', 'Shipped', 'Cancelled'), 0);
    DECLARE @oid INT = SCOPE_IDENTITY();
    DECLARE @lines INT = (ABS(CHECKSUM(NEWID())) % 4) + 1;
    DECLARE @j INT = 0; DECLARE @total DECIMAL(12,2) = 0;
    WHILE @j < @lines
    BEGIN
        DECLARE @pid INT = ((ABS(CHECKSUM(NEWID())) % 5) + 1);
        DECLARE @qty INT = ((ABS(CHECKSUM(NEWID())) % 5) + 1);
        DECLARE @lt DECIMAL(12,2) = @qty * (10 + (ABS(CHECKSUM(NEWID())) % 30));
        INSERT INTO dbo.OrderLines (OrderId, ProductId, Quantity, LineTotal) VALUES (@oid, @pid, @qty, @lt);
        SET @total = @total + @lt;
        SET @j += 1;
    END
    UPDATE dbo.Orders SET TotalUsd = @total WHERE Id = @oid;
    SET @i += 1;
END
