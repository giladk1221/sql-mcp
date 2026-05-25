-- Grant the SALES UAMI db_datareader + db_datawriter on OrdersDb
:SETVAR uami_sales "sqlmcp-uami-sales"

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = '$(uami_sales)')
    CREATE USER [$(uami_sales)] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [$(uami_sales)];
ALTER ROLE db_datawriter ADD MEMBER [$(uami_sales)];
