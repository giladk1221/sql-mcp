-- Seed APDb (3 vendors, 60 invoices)
DELETE FROM dbo.Invoices;
DELETE FROM dbo.Vendors;
DBCC CHECKIDENT ('dbo.Vendors', RESEED, 0) WITH NO_INFOMSGS;

INSERT INTO dbo.Vendors (Name, TaxId, BankRouting, BankAccount) VALUES
('Acme Office Supplies', 'V-100', '021000021', '0001234567'),
('Globex Logistics',     'V-101', '026009593', '0001234568'),
('Initech Hosting',      'V-102', '111000025', '0001234569');

-- Use actual vendor Ids (not hardcoded 1-3) in case IDENTITY starts elsewhere.
DECLARE @minId INT = (SELECT MIN(Id) FROM dbo.Vendors);
DECLARE @cnt   INT = (SELECT COUNT(*) FROM dbo.Vendors);

DECLARE @v INT = 0;
WHILE @v < 60
BEGIN
    INSERT INTO dbo.Invoices (VendorId, DueDate, AmountUsd, Status)
    VALUES (@minId + (@v % @cnt),
            DATEADD(DAY, (@v % 60) - 30, CAST(SYSUTCDATETIME() AS DATE)),
            CAST(50 + (@v * 11.7) AS DECIMAL(12,2)),
            CHOOSE(((@v % 3) + 1), 'Open', 'Paid', 'Disputed'));
    SET @v += 1;
END
