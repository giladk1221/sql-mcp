-- =========================================================================
-- OrdersDb schema  (Orders, OrderLines)
-- =========================================================================

IF OBJECT_ID('dbo.Orders') IS NULL
CREATE TABLE dbo.Orders (
    Id         INT IDENTITY(1,1) PRIMARY KEY,
    CustomerId INT           NOT NULL,
    OrderDate  DATETIME2     NOT NULL DEFAULT SYSUTCDATETIME(),
    Status     NVARCHAR(20)  NOT NULL DEFAULT 'New',
    TotalUsd   DECIMAL(12,2) NOT NULL DEFAULT 0
);

IF OBJECT_ID('dbo.OrderLines') IS NULL
CREATE TABLE dbo.OrderLines (
    Id        INT IDENTITY(1,1) PRIMARY KEY,
    OrderId   INT           NOT NULL,
    ProductId INT           NOT NULL,
    Quantity  INT           NOT NULL,
    LineTotal DECIMAL(12,2) NOT NULL,
    CONSTRAINT FK_OrderLines_Orders FOREIGN KEY (OrderId) REFERENCES dbo.Orders(Id)
);
