-- Seed GLDb (7 GL accounts, 300 journal entries)
-- IDs will start at 1 because we drop+recreate the IDENTITY by disabling/re-enabling FK
DELETE FROM dbo.JournalEntries;
DELETE FROM dbo.GLAccounts;
-- Reseed to 0 means next IDENTITY insert produces Id=1 (when table has 0 rows, SQL Server
-- starts at seed+1 only if the seed has been set by a previous CHECKIDENT call AFTER inserts).
-- To force Id=1 reliably, we seed to 0 and insert.
DBCC CHECKIDENT ('dbo.GLAccounts', RESEED, 0) WITH NO_INFOMSGS;

INSERT INTO dbo.GLAccounts (AccountNumber, Name, Type, InternalNotes) VALUES
('1000', 'Cash',                 'Asset',     'Operating account'),
('1200', 'Accounts Receivable',  'Asset',     'Reviewed weekly'),
('2000', 'Accounts Payable',     'Liability', NULL),
('3000', 'Owner Equity',         'Equity',    NULL),
('4000', 'Revenue',              'Revenue',   NULL),
('5000', 'Cost of Goods Sold',   'Expense',   NULL),
('6000', 'Operating Expenses',   'Expense',   NULL);

-- Capture the actual min/max Ids so JE FK references are guaranteed valid
DECLARE @minId INT = (SELECT MIN(Id) FROM dbo.GLAccounts);
DECLARE @cnt   INT = (SELECT COUNT(*) FROM dbo.GLAccounts);

DECLARE @k INT = 0;
WHILE @k < 300
BEGIN
    DECLARE @acct INT = @minId + (@k % @cnt);
    DECLARE @d DECIMAL(14,2) = CASE WHEN @k % 2 = 0 THEN (100 + (@k * 3)) ELSE 0 END;
    DECLARE @c DECIMAL(14,2) = CASE WHEN @k % 2 = 1 THEN (100 + (@k * 3)) ELSE 0 END;
    INSERT INTO dbo.JournalEntries (EntryDate, AccountId, DebitUsd, CreditUsd, Memo)
    VALUES (DATEADD(DAY, -(@k % 180), '2026-04-30'), @acct, @d, @c, CONCAT('JE-', @k));
    SET @k += 1;
END
