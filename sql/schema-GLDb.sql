-- =========================================================================
-- GLDb schema  (GLAccounts, JournalEntries)
-- =========================================================================

IF OBJECT_ID('dbo.GLAccounts') IS NULL
CREATE TABLE dbo.GLAccounts (
    Id            INT IDENTITY(1,1) PRIMARY KEY,
    AccountNumber NVARCHAR(20)  NOT NULL UNIQUE,
    Name          NVARCHAR(200) NOT NULL,
    Type          NVARCHAR(20)  NOT NULL,
    InternalNotes NVARCHAR(500) NULL
);

IF OBJECT_ID('dbo.JournalEntries') IS NULL
CREATE TABLE dbo.JournalEntries (
    Id        INT IDENTITY(1,1) PRIMARY KEY,
    EntryDate DATETIME2     NOT NULL,
    AccountId INT           NOT NULL,
    DebitUsd  DECIMAL(14,2) NOT NULL DEFAULT 0,
    CreditUsd DECIMAL(14,2) NOT NULL DEFAULT 0,
    Memo      NVARCHAR(500) NULL,
    CONSTRAINT FK_JE_GL FOREIGN KEY (AccountId) REFERENCES dbo.GLAccounts(Id)
);
