# SalesPro — Windows Forms (.NET 8)

## Setup
1. Install Visual Studio 2022 17.8+ with .NET desktop development and .NET 8 SDK.
2. Run Database/QuanLyBanHang_HoanChinh.sql in SQL Server Management Studio on a fresh database if needed. Existing databases should be backed up first.
3. Open SalesPro.sln. The connection is configured in SalesPro.WinForms/appsettings.json (default: .\SQLEXPRESS, database QuanLyBanHang). If SSMS uses another server name, replace Server with that exact name. For a default SQL Server instance use Server=.; for LocalDB use Server=(localdb)\\MSSQLLocalDB in JSON. Windows authentication is the default. The SQL file is included in Database/. Back up existing data before running it; the script includes sample data and tests.
4. Restore NuGet packages and build. Press F5. Sample login: admin / Admin@123 (change before real use).

## Designer
In Solution Explorer, select a form .cs file, then Shift+F7 or View Designer. All visible controls are declared in the matching Designer.cs, with a resx resource file. Dashboard charts use the Paint events of editable panels. The shared operation dialog has predeclared text boxes and combo boxes, whose content and visibility are set by the selected operation. No HTML or browser control is used.

## Scope and limitations
Dashboard uses SQL queries and date filtering; estimated gross profit uses current product purchase cost. Revenue excludes neither refunds nor subsequent adjustments. Stock chart is current inventory, not historical. Modules reuse the previous web application's parameterized SQL and stored procedures; each page has its own designer. Roles and reports are read-only; role assignment is in Staff accounts. Invoices can be inspected but printing is not implemented. No automatic promotion engine or online payment gateway. Database messages and seed data remain in their original language. The desktop application checks permissions through SQL functions; deploy with appropriately restricted database credentials. This project was generated and statically inspected on Linux, not compiled or opened in Visual Studio, and no live SQL Server was available for integration testing.
