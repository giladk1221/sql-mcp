-- Grant the FINANCE UAMI db_datareader on APDb
:SETVAR uami_finance "sqlmcp-uami-finance"

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = '$(uami_finance)')
    CREATE USER [$(uami_finance)] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [$(uami_finance)];
