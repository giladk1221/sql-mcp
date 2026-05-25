-- =========================================================================
-- APDb schema  (Vendors, Invoices)
-- =========================================================================

IF OBJECT_ID('dbo.Vendors') IS NULL
CREATE TABLE dbo.Vendors (
    Id          INT IDENTITY(1,1) PRIMARY KEY,
    Name        NVARCHAR(200) NOT NULL,
    TaxId       NVARCHAR(32)  NULL,
    BankRouting NVARCHAR(20)  NULL,
    BankAccount NVARCHAR(40)  NULL
);

IF OBJECT_ID('dbo.Invoices') IS NULL
CREATE TABLE dbo.Invoices (
    Id        INT IDENTITY(1,1) PRIMARY KEY,
    VendorId  INT           NOT NULL,
    DueDate   DATE          NOT NULL,
    AmountUsd DECIMAL(12,2) NOT NULL,
    Status    NVARCHAR(20)  NOT NULL DEFAULT 'Open',
    CONSTRAINT FK_Invoices_Vendors FOREIGN KEY (VendorId) REFERENCES dbo.Vendors(Id)
);
