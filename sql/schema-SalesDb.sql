-- =========================================================================
-- SalesDb schema  (Customers, Products)
-- Run with: sqlcmd -S <server>.database.windows.net -d SalesDb -G -i <file>
-- Idempotent.
-- =========================================================================

IF OBJECT_ID('dbo.Customers') IS NULL
CREATE TABLE dbo.Customers (
    Id      INT IDENTITY(1,1) PRIMARY KEY,
    Name    NVARCHAR(200) NOT NULL,
    Segment NVARCHAR(20)  NOT NULL DEFAULT 'SMB',
    Email   NVARCHAR(200) NULL,
    TaxId   NVARCHAR(32)  NULL
);

IF OBJECT_ID('dbo.Products') IS NULL
CREATE TABLE dbo.Products (
    Id        INT IDENTITY(1,1) PRIMARY KEY,
    Name      NVARCHAR(200) NOT NULL,
    Inventory INT           NOT NULL DEFAULT 0,
    Price     DECIMAL(10,2) NOT NULL,
    Cost      DECIMAL(10,2) NOT NULL
);
