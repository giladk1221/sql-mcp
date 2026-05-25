-- Seed SalesDb (5 customers, 5 products)
TRUNCATE TABLE dbo.Customers;
TRUNCATE TABLE dbo.Products;

INSERT INTO dbo.Customers (Name, Segment, Email, TaxId) VALUES
('Contoso Coffee',      'Mid',        'ops@contoso.example',     'US-11-1111111'),
('Fabrikam Foods',      'Enterprise', 'finance@fabrikam.example','US-22-2222222'),
('Adventure Works',     'SMB',        'orders@aw.example',       'US-33-3333333'),
('Wide World Importers','Mid',        'ap@wwi.example',          'US-44-4444444'),
('Northwind Traders',   'Enterprise', 'finance@nw.example',      'US-55-5555555');

INSERT INTO dbo.Products (Name, Inventory, Price, Cost) VALUES
('Espresso Beans 1kg',     1200, 29.95, 12.10),
('Drip Filter Pack',       5400,  9.49,  3.20),
('Cold Brew Bottle',        800, 14.50,  6.00),
('Travel Mug',             2200, 19.99,  7.40),
('Subscription Monthly',     -1, 24.99,  0.00);
