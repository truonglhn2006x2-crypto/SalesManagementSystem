-- =====================================================================
-- DATABASE QUẢN LÝ BÁN HÀNG - BẢN ĐÃ THỐNG NHẤT
-- Yêu cầu: SQL Server 2017 trở lên (dùng STRING_AGG, CREATE OR ALTER).
-- Script chạy lại được nhiều lần (re-runnable): bảng, ràng buộc, SP, view
-- và dữ liệu mẫu đều có kiểm tra tồn tại trước khi tạo.
--
-- THỨ TỰ CHẠY (do phụ thuộc giữa các bảng):
--   TV1 -> TV2 -> TV3 -> TV4 (phần A: khách hàng) -> TV5 (bảng đơn hàng)
--   -> TV4 (phần B: báo cáo, cần bảng đơn hàng của TV5) -> Phần tích hợp.
--
-- QUY ƯỚC CHUNG CỦA CẢ NHÓM:
--   1. MỘT database duy nhất: QuanLyBanHang. Không được USE database khác.
--   2. Mọi đối tượng đều có tiền tố schema dbo.
--   3. Tên: bảng số nhiều (Users), SP = usp_<Nhóm>_<Hành động> hoặc usp_<Hành động><Đối tượng>,
--      view = vw_*, hàm = fn_*, khóa chính PK_*, khóa ngoại FK_*, duy nhất UQ_*/UX_*,
--      kiểm tra CK_*, mặc định DF_*. Không dùng tiền tố sp_ (SQL Server tìm trong master trước).
--   4. Thời gian: DATETIME2(0) và SYSDATETIME() (không dùng DATETIME/GETDATE()).
--   5. Tiền: DECIMAL(18,2). Cột trạng thái dùng NVARCHAR + CHECK danh sách giá trị.
--   6. DẢI MÃ LỖI THROW (C# bắt bằng SqlException.Number), mỗi thành viên một dải riêng:
--        TV1: 50001-50099   TV2: 51001-51099   TV3: 52001-52099
--        TV4: 53001-53099   TV5: 54001-54099
--   7. Tồn kho: cột Products.StockQuantity là SỐ TỒN HIỆN TẠI DUY NHẤT.
--      Chỉ được thay đổi qua các SP của TV3 (nhập hàng, điều chỉnh) và TV5 (bán hàng, đổi trả),
--      luôn trong cùng transaction với việc ghi lịch sử kho. usp_Product_Update KHÔNG sửa tồn kho.
--   8. Bảng đơn hàng là dbo.SalesOrders / dbo.SalesOrderItems (TV4 và TV5 cùng dùng tên này).
--
-- GHI CHÚ BẢO MẬT: mật khẩu băm SHA2_256 + salt chỉ phù hợp cho bài tập. Hệ thống thật
-- nên băm bằng PBKDF2/BCrypt ở tầng C#, thêm khóa tài khoản khi nhập sai nhiều lần,
-- và bắt buộc kết nối SQL Server qua TLS.
-- =====================================================================

IF DB_ID(N'QuanLyBanHang') IS NULL
    CREATE DATABASE QuanLyBanHang;
GO

USE QuanLyBanHang;
GO


-- =====================================================
-- THÀNH VIÊN 1: QUẢN LÝ TÀI KHOẢN VÀ PHÂN QUYỀN
-- =====================================================

-- NHIỆM VỤ 1: TẠO CÁC BẢNG TÀI KHOẢN VÀ PHÂN QUYỀN.
-- Ghi chú: ở bước này chỉ tạo bảng và cột. Các ràng buộc được thêm ở NHIỆM VỤ 2.

-- 1.1. Tạo bảng Users (Lưu thông tin tài khoản người dùng).
-- Mật khẩu KHÔNG lưu dạng chữ thường: PasswordHash = SHA2_256(Salt + Password), mỗi tài khoản một Salt riêng.
IF OBJECT_ID(N'dbo.Users', N'U') IS NULL
CREATE TABLE dbo.Users (
    UserID           INT IDENTITY(1,1) NOT NULL,   -- Khóa chính, các bảng khác (đơn hàng, nhật ký...) tham chiếu cột này
    Username         NVARCHAR(50)      NOT NULL,   -- Tên đăng nhập
    PasswordHash     VARBINARY(32)     NOT NULL,   -- Mật khẩu đã băm
    PasswordSalt     UNIQUEIDENTIFIER  NOT NULL,   -- Salt dùng để băm mật khẩu
    FullName         NVARCHAR(100)     NOT NULL,   -- Họ tên
    Email            NVARCHAR(100)     NULL,
    Phone            NVARCHAR(15)      NULL,
    IsActive         BIT               NOT NULL,   -- 1 = đang hoạt động, 0 = bị khóa
    LastLoginAt      DATETIME2(0)      NULL,       -- Lần đăng nhập gần nhất
    CreatedAt        DATETIME2(0)      NOT NULL,
    UpdatedAt        DATETIME2(0)      NULL
);
GO

-- 1.2. Tạo bảng Roles (Lưu danh sách vai trò người dùng).
IF OBJECT_ID(N'dbo.Roles', N'U') IS NULL
CREATE TABLE dbo.Roles (
    RoleID      INT IDENTITY(1,1) NOT NULL,
    RoleName    NVARCHAR(50)      NOT NULL,        -- Admin, Manager, Sales, Customer
    Description NVARCHAR(200)     NULL
);
GO

-- 1.3. Tạo bảng Permissions (Lưu danh sách quyền hạn).
IF OBJECT_ID(N'dbo.Permissions', N'U') IS NULL
CREATE TABLE dbo.Permissions (
    PermissionID   INT IDENTITY(1,1) NOT NULL,
    PermissionCode VARCHAR(50)       NOT NULL,     -- Mã quyền dùng trong code C#, ví dụ: ORDER_CREATE
    PermissionName NVARCHAR(100)     NOT NULL,     -- Tên hiển thị
    Description    NVARCHAR(200)     NULL
);
GO

-- 1.4. Tạo bảng UserRoles (Liên kết tài khoản với vai trò).
IF OBJECT_ID(N'dbo.UserRoles', N'U') IS NULL
CREATE TABLE dbo.UserRoles (
    UserID     INT          NOT NULL,
    RoleID     INT          NOT NULL,
    AssignedAt DATETIME2(0) NOT NULL
);
GO

-- 1.5. Tạo bảng RolePermissions (Liên kết vai trò với quyền hạn).
IF OBJECT_ID(N'dbo.RolePermissions', N'U') IS NULL
CREATE TABLE dbo.RolePermissions (
    RoleID       INT NOT NULL,
    PermissionID INT NOT NULL
);
GO


-- NHIỆM VỤ 2: THIẾT LẬP CÁC RÀNG BUỘC DỮ LIỆU.
-- (Mỗi ràng buộc đều kiểm tra tồn tại trước nên chạy lại không bị lỗi.)

-- 2.1. Thiết lập khóa chính (PRIMARY KEY).
IF OBJECT_ID(N'dbo.PK_Users', N'PK') IS NULL           ALTER TABLE dbo.Users           ADD CONSTRAINT PK_Users           PRIMARY KEY (UserID);
IF OBJECT_ID(N'dbo.PK_Roles', N'PK') IS NULL           ALTER TABLE dbo.Roles           ADD CONSTRAINT PK_Roles           PRIMARY KEY (RoleID);
IF OBJECT_ID(N'dbo.PK_Permissions', N'PK') IS NULL     ALTER TABLE dbo.Permissions     ADD CONSTRAINT PK_Permissions     PRIMARY KEY (PermissionID);
IF OBJECT_ID(N'dbo.PK_UserRoles', N'PK') IS NULL       ALTER TABLE dbo.UserRoles       ADD CONSTRAINT PK_UserRoles       PRIMARY KEY (UserID, RoleID);
IF OBJECT_ID(N'dbo.PK_RolePermissions', N'PK') IS NULL ALTER TABLE dbo.RolePermissions ADD CONSTRAINT PK_RolePermissions PRIMARY KEY (RoleID, PermissionID);
GO

-- 2.2. Thiết lập khóa ngoại (FOREIGN KEY).
-- Xóa user  -> tự xóa các dòng gán vai trò của user đó.
-- Xóa role  -> bị chặn nếu vẫn còn user đang giữ vai trò đó.
-- Xóa role/permission -> tự xóa các dòng trong RolePermissions.
IF OBJECT_ID(N'dbo.FK_UserRoles_Users', N'F') IS NULL
    ALTER TABLE dbo.UserRoles ADD CONSTRAINT FK_UserRoles_Users
        FOREIGN KEY (UserID) REFERENCES dbo.Users(UserID) ON DELETE CASCADE;
IF OBJECT_ID(N'dbo.FK_UserRoles_Roles', N'F') IS NULL
    ALTER TABLE dbo.UserRoles ADD CONSTRAINT FK_UserRoles_Roles
        FOREIGN KEY (RoleID) REFERENCES dbo.Roles(RoleID);
IF OBJECT_ID(N'dbo.FK_RolePermissions_Roles', N'F') IS NULL
    ALTER TABLE dbo.RolePermissions ADD CONSTRAINT FK_RolePermissions_Roles
        FOREIGN KEY (RoleID) REFERENCES dbo.Roles(RoleID) ON DELETE CASCADE;
IF OBJECT_ID(N'dbo.FK_RolePermissions_Permissions', N'F') IS NULL
    ALTER TABLE dbo.RolePermissions ADD CONSTRAINT FK_RolePermissions_Permissions
        FOREIGN KEY (PermissionID) REFERENCES dbo.Permissions(PermissionID) ON DELETE CASCADE;
GO

-- 2.3. Thiết lập UNIQUE cho tên đăng nhập, tên vai trò, mã quyền, email.
IF OBJECT_ID(N'dbo.UQ_Users_Username', N'UQ') IS NULL   ALTER TABLE dbo.Users       ADD CONSTRAINT UQ_Users_Username   UNIQUE (Username);
IF OBJECT_ID(N'dbo.UQ_Roles_RoleName', N'UQ') IS NULL   ALTER TABLE dbo.Roles       ADD CONSTRAINT UQ_Roles_RoleName   UNIQUE (RoleName);
IF OBJECT_ID(N'dbo.UQ_Permissions_Code', N'UQ') IS NULL ALTER TABLE dbo.Permissions ADD CONSTRAINT UQ_Permissions_Code UNIQUE (PermissionCode);
GO
-- Email có thể để trống (NULL) nhưng nếu có thì không được trùng.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_Users_Email' AND object_id = OBJECT_ID(N'dbo.Users'))
    CREATE UNIQUE NONCLUSTERED INDEX UX_Users_Email ON dbo.Users(Email) WHERE Email IS NOT NULL;
GO

-- 2.4. Thiết lập CHECK và DEFAULT phù hợp.
-- DEFAULT
IF OBJECT_ID(N'dbo.DF_Users_IsActive', N'D') IS NULL       ALTER TABLE dbo.Users     ADD CONSTRAINT DF_Users_IsActive       DEFAULT 1             FOR IsActive;
IF OBJECT_ID(N'dbo.DF_Users_CreatedAt', N'D') IS NULL      ALTER TABLE dbo.Users     ADD CONSTRAINT DF_Users_CreatedAt      DEFAULT SYSDATETIME() FOR CreatedAt;
IF OBJECT_ID(N'dbo.DF_UserRoles_AssignedAt', N'D') IS NULL ALTER TABLE dbo.UserRoles ADD CONSTRAINT DF_UserRoles_AssignedAt DEFAULT SYSDATETIME() FOR AssignedAt;
GO
-- CHECK
-- Username: tối thiểu 3 ký tự, chỉ gồm chữ không dấu, số, dấu chấm, dấu gạch dưới.
IF OBJECT_ID(N'dbo.CK_Users_Username', N'C') IS NULL
    ALTER TABLE dbo.Users ADD CONSTRAINT CK_Users_Username
        CHECK (LEN(Username) >= 3 AND Username COLLATE Latin1_General_BIN2 NOT LIKE N'%[^a-zA-Z0-9._]%');
IF OBJECT_ID(N'dbo.CK_Users_FullName', N'C') IS NULL
    ALTER TABLE dbo.Users ADD CONSTRAINT CK_Users_FullName
        CHECK (LEN(LTRIM(RTRIM(FullName))) > 0);
IF OBJECT_ID(N'dbo.CK_Users_Email', N'C') IS NULL
    ALTER TABLE dbo.Users ADD CONSTRAINT CK_Users_Email
        CHECK (Email IS NULL OR (Email LIKE N'_%@_%._%' AND Email NOT LIKE N'% %'));
IF OBJECT_ID(N'dbo.CK_Users_Phone', N'C') IS NULL
    ALTER TABLE dbo.Users ADD CONSTRAINT CK_Users_Phone
        CHECK (Phone IS NULL OR (LEN(Phone) BETWEEN 9 AND 15 AND Phone NOT LIKE N'%[^0-9+]%'));
IF OBJECT_ID(N'dbo.CK_Roles_RoleName', N'C') IS NULL
    ALTER TABLE dbo.Roles ADD CONSTRAINT CK_Roles_RoleName
        CHECK (LEN(LTRIM(RTRIM(RoleName))) > 0);
-- PermissionCode: chỉ gồm chữ HOA, số, dấu gạch dưới.
IF OBJECT_ID(N'dbo.CK_Permissions_Code', N'C') IS NULL
    ALTER TABLE dbo.Permissions ADD CONSTRAINT CK_Permissions_Code
        CHECK (PermissionCode COLLATE Latin1_General_BIN2 NOT LIKE '%[^A-Z0-9_]%');
GO


-- NHIỆM VỤ 3: TẠO CÁC STORED PROCEDURE.
-- Quy ước lỗi: các SP quản lý dùng THROW với mã lỗi tự định nghĩa để C# bắt bằng SqlException (ex.Number, ex.Message).
--   50001 Tên đăng nhập không hợp lệ        50007 Tài khoản không tồn tại
--   50002 Mật khẩu quá ngắn (< 6 ký tự)     50008 Mật khẩu cũ không đúng
--   50003 Họ tên trống                      50009 Không được khóa/xóa/gỡ quyền Admin hoạt động cuối cùng
--   50004 Tên đăng nhập đã tồn tại          50010 Tài khoản đã phát sinh dữ liệu, không thể xóa (hãy khóa)
--   50005 Email đã tồn tại                  50011 Email không đúng định dạng
--   50006 Vai trò không tồn tại             50012 Số điện thoại không đúng định dạng (9-15 ký tự, chỉ số và dấu +)
-- usp_User_Login KHÔNG throw mà trả về 1 dòng có ResultCode: 1 = thành công, 0 = sai thông tin, -1 = tài khoản bị khóa.

-- Hàm băm mật khẩu (dùng chung cho tạo tài khoản, đăng nhập, đổi mật khẩu).
CREATE OR ALTER FUNCTION dbo.fn_HashPassword (@Password NVARCHAR(100), @Salt UNIQUEIDENTIFIER)
RETURNS VARBINARY(32)
AS
BEGIN
    RETURN HASHBYTES('SHA2_256', CONCAT(CONVERT(NVARCHAR(36), @Salt), @Password));
END;
GO

-- Hàm kiểm tra tài khoản có phải là Admin đang hoạt động DUY NHẤT hay không (1 = đúng).
-- Dùng để chặn khóa/xóa/gỡ quyền của Admin cuối cùng, tránh hệ thống không còn ai quản trị.
CREATE OR ALTER FUNCTION dbo.fn_IsLastActiveAdmin (@UserID INT)
RETURNS BIT
AS
BEGIN
    DECLARE @Result BIT = 0;

    IF EXISTS (SELECT 1
               FROM dbo.Users u
               JOIN dbo.UserRoles ur ON ur.UserID = u.UserID
               JOIN dbo.Roles r      ON r.RoleID = ur.RoleID
               WHERE u.UserID = @UserID AND u.IsActive = 1 AND r.RoleName = N'Admin')
       AND NOT EXISTS (SELECT 1
               FROM dbo.Users u
               JOIN dbo.UserRoles ur ON ur.UserID = u.UserID
               JOIN dbo.Roles r      ON r.RoleID = ur.RoleID
               WHERE u.UserID <> @UserID AND u.IsActive = 1 AND r.RoleName = N'Admin')
        SET @Result = 1;

    RETURN @Result;
END;
GO

-- Hàm kiểm tra tài khoản có quyền hay không (1 = có). Tài khoản bị khóa thì luôn trả 0.
CREATE OR ALTER FUNCTION dbo.fn_HasPermission (@UserID INT, @PermissionCode VARCHAR(50))
RETURNS BIT
AS
BEGIN
    DECLARE @Result BIT = 0;

    IF EXISTS (SELECT 1
               FROM dbo.Users u
               JOIN dbo.UserRoles ur       ON ur.UserID = u.UserID
               JOIN dbo.RolePermissions rp ON rp.RoleID = ur.RoleID
               JOIN dbo.Permissions p      ON p.PermissionID = rp.PermissionID
               WHERE u.UserID = @UserID AND u.IsActive = 1 AND p.PermissionCode = @PermissionCode)
        SET @Result = 1;

    RETURN @Result;
END;
GO

-- 3.1. Tạo Stored Procedure quản lý tài khoản.

-- Tạo tài khoản mới (kèm gán 1 vai trò). Trả về UserID mới qua tham số OUTPUT @NewUserID.
CREATE OR ALTER PROCEDURE dbo.usp_User_Create
    @Username  NVARCHAR(50),
    @Password  NVARCHAR(100),
    @FullName  NVARCHAR(100),
    @Email     NVARCHAR(100) = NULL,
    @Phone     NVARCHAR(15)  = NULL,
    @RoleName  NVARCHAR(50)  = N'Customer',
    @NewUserID INT           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @Username = LTRIM(RTRIM(@Username));
    SET @FullName = LTRIM(RTRIM(@FullName));
    SET @Email    = NULLIF(LTRIM(RTRIM(@Email)), N'');
    SET @Phone    = NULLIF(LTRIM(RTRIM(@Phone)), N'');

    IF @Username IS NULL OR LEN(@Username) < 3
       OR @Username COLLATE Latin1_General_BIN2 LIKE N'%[^a-zA-Z0-9._]%'
    BEGIN
        THROW 50001, N'Tên đăng nhập phải từ 3 ký tự, chỉ gồm chữ không dấu, số, dấu chấm hoặc gạch dưới.', 1;
    END;

    IF @Password IS NULL OR LEN(@Password) < 6
    BEGIN
        THROW 50002, N'Mật khẩu phải có ít nhất 6 ký tự.', 1;
    END;

    IF @FullName IS NULL OR @FullName = N''
    BEGIN
        THROW 50003, N'Họ tên không được để trống.', 1;
    END;

    IF @Email IS NOT NULL AND (@Email NOT LIKE N'_%@_%._%' OR @Email LIKE N'% %')
    BEGIN
        THROW 50011, N'Email không đúng định dạng.', 1;
    END;

    IF @Phone IS NOT NULL AND (LEN(@Phone) NOT BETWEEN 9 AND 15 OR @Phone LIKE N'%[^0-9+]%')
    BEGIN
        THROW 50012, N'Số điện thoại không đúng định dạng.', 1;
    END;

    IF EXISTS (SELECT 1 FROM dbo.Users WHERE Username = @Username)
    BEGIN
        THROW 50004, N'Tên đăng nhập đã tồn tại.', 1;
    END;

    IF @Email IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.Users WHERE Email = @Email)
    BEGIN
        THROW 50005, N'Email đã được sử dụng bởi tài khoản khác.', 1;
    END;

    DECLARE @RoleID INT = (SELECT RoleID FROM dbo.Roles WHERE RoleName = @RoleName);
    IF @RoleID IS NULL
    BEGIN
        THROW 50006, N'Vai trò không tồn tại.', 1;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @Salt UNIQUEIDENTIFIER = NEWID();

        INSERT INTO dbo.Users (Username, PasswordHash, PasswordSalt, FullName, Email, Phone)
        VALUES (@Username, dbo.fn_HashPassword(@Password, @Salt), @Salt, @FullName, @Email, @Phone);

        SET @NewUserID = SCOPE_IDENTITY();

        INSERT INTO dbo.UserRoles (UserID, RoleID) VALUES (@NewUserID, @RoleID);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

-- Lấy thông tin 1 tài khoản (không trả mật khẩu).
CREATE OR ALTER PROCEDURE dbo.usp_User_GetById
    @UserID INT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    SELECT u.UserID, u.Username, u.FullName, u.Email, u.Phone, u.IsActive,
           u.LastLoginAt, u.CreatedAt, u.UpdatedAt,
           (SELECT STRING_AGG(r.RoleName, N', ')
            FROM dbo.UserRoles ur JOIN dbo.Roles r ON r.RoleID = ur.RoleID
            WHERE ur.UserID = u.UserID) AS RoleNames
    FROM dbo.Users u
    WHERE u.UserID = @UserID;
END;
GO

-- Đổi mật khẩu (người dùng tự đổi, phải nhập đúng mật khẩu cũ).
CREATE OR ALTER PROCEDURE dbo.usp_User_ChangePassword
    @UserID      INT,
    @OldPassword NVARCHAR(100),
    @NewPassword NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Salt UNIQUEIDENTIFIER, @Hash VARBINARY(32);
    SELECT @Salt = PasswordSalt, @Hash = PasswordHash FROM dbo.Users WHERE UserID = @UserID;

    IF @Salt IS NULL
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    IF @OldPassword IS NULL OR dbo.fn_HashPassword(@OldPassword, @Salt) <> @Hash
    BEGIN
        THROW 50008, N'Mật khẩu cũ không đúng.', 1;
    END;

    IF @NewPassword IS NULL OR LEN(@NewPassword) < 6
    BEGIN
        THROW 50002, N'Mật khẩu mới phải có ít nhất 6 ký tự.', 1;
    END;

    SET @Salt = NEWID();
    UPDATE dbo.Users
    SET PasswordSalt = @Salt,
        PasswordHash = dbo.fn_HashPassword(@NewPassword, @Salt),
        UpdatedAt    = SYSDATETIME()
    WHERE UserID = @UserID;
END;
GO

-- Đặt lại mật khẩu (dành cho Admin, không cần mật khẩu cũ).
CREATE OR ALTER PROCEDURE dbo.usp_User_ResetPassword
    @UserID      INT,
    @NewPassword NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    IF @NewPassword IS NULL OR LEN(@NewPassword) < 6
    BEGIN
        THROW 50002, N'Mật khẩu mới phải có ít nhất 6 ký tự.', 1;
    END;

    DECLARE @Salt UNIQUEIDENTIFIER = NEWID();
    UPDATE dbo.Users
    SET PasswordSalt = @Salt,
        PasswordHash = dbo.fn_HashPassword(@NewPassword, @Salt),
        UpdatedAt    = SYSDATETIME()
    WHERE UserID = @UserID;
END;
GO

-- Gán thêm vai trò cho tài khoản (đã có rồi thì bỏ qua).
CREATE OR ALTER PROCEDURE dbo.usp_User_AssignRole
    @UserID   INT,
    @RoleName NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    DECLARE @RoleID INT = (SELECT RoleID FROM dbo.Roles WHERE RoleName = @RoleName);
    IF @RoleID IS NULL
    BEGIN
        THROW 50006, N'Vai trò không tồn tại.', 1;
    END;

    IF NOT EXISTS (SELECT 1 FROM dbo.UserRoles WHERE UserID = @UserID AND RoleID = @RoleID)
        INSERT INTO dbo.UserRoles (UserID, RoleID) VALUES (@UserID, @RoleID);
END;
GO

-- Gỡ vai trò khỏi tài khoản.
CREATE OR ALTER PROCEDURE dbo.usp_User_RemoveRole
    @UserID   INT,
    @RoleName NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    DECLARE @RoleID INT = (SELECT RoleID FROM dbo.Roles WHERE RoleName = @RoleName);
    IF @RoleID IS NULL
    BEGIN
        THROW 50006, N'Vai trò không tồn tại.', 1;
    END;

    IF @RoleName = N'Admin' AND dbo.fn_IsLastActiveAdmin(@UserID) = 1
    BEGIN
        THROW 50009, N'Không thể gỡ quyền Admin của quản trị viên hoạt động cuối cùng.', 1;
    END;

    DELETE FROM dbo.UserRoles WHERE UserID = @UserID AND RoleID = @RoleID;
END;
GO

-- Xóa tài khoản. Nếu tài khoản đã phát sinh dữ liệu ở bảng khác (nhật ký, đơn hàng, khách hàng...)
-- thì không xóa được (vi phạm khóa ngoại) -> nên khóa tài khoản thay vì xóa.
CREATE OR ALTER PROCEDURE dbo.usp_User_Delete
    @UserID INT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    IF dbo.fn_IsLastActiveAdmin(@UserID) = 1
    BEGIN
        THROW 50009, N'Không thể xóa quản trị viên hoạt động cuối cùng.', 1;
    END;

    BEGIN TRY
        DELETE FROM dbo.Users WHERE UserID = @UserID;   -- UserRoles tự xóa theo (ON DELETE CASCADE)
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() = 547   -- vi phạm khóa ngoại từ bảng khác
        BEGIN
            THROW 50010, N'Tài khoản đã phát sinh dữ liệu nên không thể xóa. Hãy khóa tài khoản thay vì xóa.', 1;
        END;
        THROW;
    END CATCH;
END;
GO

-- 3.2. Tạo Stored Procedure tìm kiếm người dùng.
-- Tìm theo từ khóa (username/họ tên/email/số điện thoại), lọc theo vai trò và trạng thái, có phân trang.
-- Cột TotalRows = tổng số dòng khớp điều kiện (dùng để tính số trang trên giao diện).
CREATE OR ALTER PROCEDURE dbo.usp_User_Search
    @Keyword    NVARCHAR(100) = NULL,
    @RoleName   NVARCHAR(50)  = NULL,
    @IsActive   BIT           = NULL,
    @PageNumber INT           = 1,
    @PageSize   INT           = 20
AS
BEGIN
    SET NOCOUNT ON;

    SET @Keyword = NULLIF(LTRIM(RTRIM(@Keyword)), N'');
    IF @PageNumber IS NULL OR @PageNumber < 1 SET @PageNumber = 1;
    IF @PageSize   IS NULL OR @PageSize   < 1 SET @PageSize   = 20;

    SELECT u.UserID, u.Username, u.FullName, u.Email, u.Phone, u.IsActive,
           u.LastLoginAt, u.CreatedAt,
           (SELECT STRING_AGG(r.RoleName, N', ')
            FROM dbo.UserRoles ur JOIN dbo.Roles r ON r.RoleID = ur.RoleID
            WHERE ur.UserID = u.UserID) AS RoleNames,
           COUNT(*) OVER () AS TotalRows
    FROM dbo.Users u
    WHERE (@Keyword IS NULL
           OR u.Username LIKE N'%' + @Keyword + N'%'
           OR u.FullName LIKE N'%' + @Keyword + N'%'
           OR u.Email    LIKE N'%' + @Keyword + N'%'
           OR u.Phone    LIKE N'%' + @Keyword + N'%')
      AND (@IsActive IS NULL OR u.IsActive = @IsActive)
      AND (@RoleName IS NULL OR EXISTS (SELECT 1
                                        FROM dbo.UserRoles ur JOIN dbo.Roles r ON r.RoleID = ur.RoleID
                                        WHERE ur.UserID = u.UserID AND r.RoleName = @RoleName))
    ORDER BY u.UserID
    OFFSET (@PageNumber - 1) * @PageSize ROWS FETCH NEXT @PageSize ROWS ONLY;
END;
GO

-- 3.3. Tạo Stored Procedure cập nhật thông tin tài khoản.
-- Cập nhật họ tên, email, số điện thoại (không đổi username/mật khẩu/vai trò - đã có SP riêng).
-- Lưu ý: đây là cập nhật toàn bộ 3 trường; C# phải gửi đủ giá trị hiện tại của Email/Phone nếu muốn giữ nguyên.
CREATE OR ALTER PROCEDURE dbo.usp_User_Update
    @UserID   INT,
    @FullName NVARCHAR(100),
    @Email    NVARCHAR(100) = NULL,
    @Phone    NVARCHAR(15)  = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SET @FullName = LTRIM(RTRIM(@FullName));
    SET @Email    = NULLIF(LTRIM(RTRIM(@Email)), N'');
    SET @Phone    = NULLIF(LTRIM(RTRIM(@Phone)), N'');

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    IF @FullName IS NULL OR @FullName = N''
    BEGIN
        THROW 50003, N'Họ tên không được để trống.', 1;
    END;

    IF @Email IS NOT NULL AND (@Email NOT LIKE N'_%@_%._%' OR @Email LIKE N'% %')
    BEGIN
        THROW 50011, N'Email không đúng định dạng.', 1;
    END;

    IF @Phone IS NOT NULL AND (LEN(@Phone) NOT BETWEEN 9 AND 15 OR @Phone LIKE N'%[^0-9+]%')
    BEGIN
        THROW 50012, N'Số điện thoại không đúng định dạng.', 1;
    END;

    IF @Email IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.Users WHERE Email = @Email AND UserID <> @UserID)
    BEGIN
        THROW 50005, N'Email đã được sử dụng bởi tài khoản khác.', 1;
    END;

    UPDATE dbo.Users
    SET FullName  = @FullName,
        Email     = @Email,
        Phone     = @Phone,
        UpdatedAt = SYSDATETIME()
    WHERE UserID = @UserID;
END;
GO

-- 3.4. Tạo Stored Procedure khóa và mở khóa tài khoản.
-- Khóa/mở khóa do Admin thực hiện thủ công (IsActive: 1 = hoạt động, 0 = bị khóa).
-- Tài khoản bị khóa không đăng nhập được và không có quyền nào.
CREATE OR ALTER PROCEDURE dbo.usp_User_Lock
    @UserID INT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    IF dbo.fn_IsLastActiveAdmin(@UserID) = 1
    BEGIN
        THROW 50009, N'Không thể khóa quản trị viên hoạt động cuối cùng.', 1;
    END;

    UPDATE dbo.Users
    SET IsActive  = 0,
        UpdatedAt = SYSDATETIME()
    WHERE UserID = @UserID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_User_Unlock
    @UserID INT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
    BEGIN
        THROW 50007, N'Tài khoản không tồn tại.', 1;
    END;

    UPDATE dbo.Users
    SET IsActive  = 1,
        UpdatedAt = SYSDATETIME()
    WHERE UserID = @UserID;
END;
GO

-- 3.5. (Bổ sung) Stored Procedure đăng nhập và lấy danh sách quyền - cần cho phần kiểm thử 5.1, 5.2 và cho Windows Forms.
-- usp_User_Login luôn trả về đúng 1 dòng: ResultCode, Message, UserID, Username, FullName, RoleNames.
--   ResultCode =  1 : đăng nhập thành công (UserID, Username... có giá trị)
--   ResultCode =  0 : sai tên đăng nhập hoặc mật khẩu (không tiết lộ là sai cái nào)
--   ResultCode = -1 : đúng mật khẩu nhưng tài khoản đang bị Admin khóa
CREATE OR ALTER PROCEDURE dbo.usp_User_Login
    @Username NVARCHAR(50),
    @Password NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserID INT, @StoredUsername NVARCHAR(50), @FullName NVARCHAR(100),
            @Salt UNIQUEIDENTIFIER, @Hash VARBINARY(32), @IsActive BIT;
    DECLARE @Code INT, @Message NVARCHAR(200), @RoleNames NVARCHAR(500);

    SELECT @UserID = UserID, @StoredUsername = Username, @FullName = FullName,
           @Salt = PasswordSalt, @Hash = PasswordHash, @IsActive = IsActive
    FROM dbo.Users
    WHERE Username = LTRIM(RTRIM(@Username));

    IF @UserID IS NULL OR @Password IS NULL OR dbo.fn_HashPassword(@Password, @Salt) <> @Hash
    BEGIN
        -- Sai thông tin đăng nhập
        SET @Code = 0;
        SET @Message = N'Tên đăng nhập hoặc mật khẩu không đúng.';
        SET @UserID = NULL;
        SET @StoredUsername = NULL;
        SET @FullName = NULL;
    END
    ELSE IF @IsActive = 0
    BEGIN
        -- Đúng mật khẩu nhưng tài khoản đang bị khóa
        SET @Code = -1;
        SET @Message = N'Tài khoản đã bị khóa. Vui lòng liên hệ quản trị viên.';
        SET @UserID = NULL;
        SET @StoredUsername = NULL;
        SET @FullName = NULL;
    END
    ELSE
    BEGIN
        -- Đăng nhập thành công
        SET @Code = 1;
        SET @Message = N'Đăng nhập thành công.';

        UPDATE dbo.Users SET LastLoginAt = SYSDATETIME() WHERE UserID = @UserID;

        SELECT @RoleNames = STRING_AGG(r.RoleName, N', ')
        FROM dbo.UserRoles ur JOIN dbo.Roles r ON r.RoleID = ur.RoleID
        WHERE ur.UserID = @UserID;
    END;

    SELECT @Code AS ResultCode, @Message AS Message, @UserID AS UserID,
           @StoredUsername AS Username, @FullName AS FullName, @RoleNames AS RoleNames;
END;
GO

-- Lấy danh sách mã quyền của tài khoản (để Windows Forms ẩn/hiện chức năng sau khi đăng nhập).
CREATE OR ALTER PROCEDURE dbo.usp_User_GetPermissions
    @UserID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT DISTINCT p.PermissionCode, p.PermissionName
    FROM dbo.Users u
    JOIN dbo.UserRoles ur       ON ur.UserID = u.UserID
    JOIN dbo.RolePermissions rp ON rp.RoleID = ur.RoleID
    JOIN dbo.Permissions p      ON p.PermissionID = rp.PermissionID
    WHERE u.UserID = @UserID AND u.IsActive = 1
    ORDER BY p.PermissionCode;
END;
GO


-- NHIỆM VỤ 4: TẠO DỮ LIỆU MẪU (mỗi dòng đều kiểm tra đã tồn tại chưa nên chạy lại được).
-- Mật khẩu mẫu chỉ dùng để test: Admin@123, Manager@123, Sales@123, Customer@123 -> PHẢI đổi khi dùng thật.

-- 4.5. Thêm dữ liệu vai trò và quyền hạn.
-- (Chạy TRƯỚC 4.1-4.4 vì tài khoản cần có vai trò để gán.)
INSERT INTO dbo.Roles (RoleName, Description)
SELECT v.RoleName, v.Description
FROM (VALUES
    (N'Admin',    N'Quản trị hệ thống: toàn quyền, quản lý tài khoản và cấu hình'),
    (N'Manager',  N'Quản lý cửa hàng: sản phẩm, kho, nhập hàng, khách hàng, đơn hàng, báo cáo'),
    (N'Sales',    N'Nhân viên bán hàng: tạo đơn, thanh toán, hóa đơn, đổi trả, quản lý khách hàng'),
    (N'Customer', N'Khách hàng: xem sản phẩm và đặt hàng')
) AS v(RoleName, Description)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Roles r WHERE r.RoleName = v.RoleName);
GO

INSERT INTO dbo.Permissions (PermissionCode, PermissionName)
SELECT v.PermissionCode, v.PermissionName
FROM (VALUES
    ('USER_VIEW',         N'Xem danh sách tài khoản'),
    ('USER_MANAGE',       N'Quản lý tài khoản (thêm, sửa, khóa, xóa)'),
    ('ROLE_MANAGE',       N'Quản lý vai trò và phân quyền'),
    ('PRODUCT_VIEW',      N'Xem sản phẩm'),
    ('PRODUCT_MANAGE',    N'Quản lý sản phẩm và danh mục'),
    ('PROMOTION_MANAGE',  N'Quản lý khuyến mãi'),
    ('INVENTORY_VIEW',    N'Xem tồn kho'),
    ('INVENTORY_MANAGE',  N'Quản lý kho, điều chỉnh tồn kho'),
    ('SUPPLIER_MANAGE',   N'Quản lý nhà cung cấp'),
    ('PURCHASE_MANAGE',   N'Quản lý phiếu nhập hàng'),
    ('CUSTOMER_VIEW',     N'Xem khách hàng'),
    ('CUSTOMER_MANAGE',   N'Quản lý khách hàng'),
    ('ORDER_VIEW',        N'Xem đơn hàng'),
    ('ORDER_CREATE',      N'Tạo đơn hàng'),
    ('PAYMENT_PROCESS',   N'Xử lý thanh toán'),
    ('INVOICE_CREATE',    N'Tạo hóa đơn'),
    ('RETURN_PROCESS',    N'Xử lý đổi trả và hoàn tiền'),
    ('REPORT_VIEW',       N'Xem báo cáo và Dashboard'),
    ('AUDIT_VIEW',        N'Xem nhật ký hoạt động'),
    ('SETTING_MANAGE',    N'Quản lý cấu hình hệ thống')
) AS v(PermissionCode, PermissionName)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Permissions p WHERE p.PermissionCode = v.PermissionCode);
GO

-- Admin: toàn bộ quyền.
INSERT INTO dbo.RolePermissions (RoleID, PermissionID)
SELECT r.RoleID, p.PermissionID
FROM dbo.Roles r CROSS JOIN dbo.Permissions p
WHERE r.RoleName = N'Admin'
  AND NOT EXISTS (SELECT 1 FROM dbo.RolePermissions rp WHERE rp.RoleID = r.RoleID AND rp.PermissionID = p.PermissionID);

-- Manager: tất cả trừ quản lý tài khoản, phân quyền và cấu hình hệ thống.
INSERT INTO dbo.RolePermissions (RoleID, PermissionID)
SELECT r.RoleID, p.PermissionID
FROM dbo.Roles r CROSS JOIN dbo.Permissions p
WHERE r.RoleName = N'Manager'
  AND p.PermissionCode NOT IN ('USER_MANAGE', 'ROLE_MANAGE', 'SETTING_MANAGE')
  AND NOT EXISTS (SELECT 1 FROM dbo.RolePermissions rp WHERE rp.RoleID = r.RoleID AND rp.PermissionID = p.PermissionID);

-- Sales: nghiệp vụ bán hàng.
INSERT INTO dbo.RolePermissions (RoleID, PermissionID)
SELECT r.RoleID, p.PermissionID
FROM dbo.Roles r JOIN dbo.Permissions p
  ON p.PermissionCode IN ('PRODUCT_VIEW', 'INVENTORY_VIEW', 'CUSTOMER_VIEW', 'CUSTOMER_MANAGE',
                          'ORDER_VIEW', 'ORDER_CREATE', 'PAYMENT_PROCESS', 'INVOICE_CREATE', 'RETURN_PROCESS')
WHERE r.RoleName = N'Sales'
  AND NOT EXISTS (SELECT 1 FROM dbo.RolePermissions rp WHERE rp.RoleID = r.RoleID AND rp.PermissionID = p.PermissionID);

-- Customer: xem sản phẩm và đặt hàng.
INSERT INTO dbo.RolePermissions (RoleID, PermissionID)
SELECT r.RoleID, p.PermissionID
FROM dbo.Roles r JOIN dbo.Permissions p
  ON p.PermissionCode IN ('PRODUCT_VIEW', 'ORDER_CREATE')
WHERE r.RoleName = N'Customer'
  AND NOT EXISTS (SELECT 1 FROM dbo.RolePermissions rp WHERE rp.RoleID = r.RoleID AND rp.PermissionID = p.PermissionID);
GO

-- 4.1. Thêm tài khoản Admin.
IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username = N'admin')
    EXEC dbo.usp_User_Create @Username = N'admin', @Password = N'Admin@123',
         @FullName = N'Quản Trị Viên', @Email = N'admin@shop.vn', @Phone = N'0901000001', @RoleName = N'Admin';

-- 4.2. Thêm tài khoản Manager.
IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username = N'manager01')
    EXEC dbo.usp_User_Create @Username = N'manager01', @Password = N'Manager@123',
         @FullName = N'Nguyễn Văn Quản', @Email = N'manager01@shop.vn', @Phone = N'0901000002', @RoleName = N'Manager';

-- 4.3. Thêm tài khoản Sales.
IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username = N'sales01')
    EXEC dbo.usp_User_Create @Username = N'sales01', @Password = N'Sales@123',
         @FullName = N'Trần Thị Bán', @Email = N'sales01@shop.vn', @Phone = N'0901000003', @RoleName = N'Sales';
IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username = N'sales02')
    EXEC dbo.usp_User_Create @Username = N'sales02', @Password = N'Sales@123',
         @FullName = N'Lê Văn Hàng', @Email = N'sales02@shop.vn', @Phone = N'0901000004', @RoleName = N'Sales';

-- 4.4. Thêm tài khoản Customer.
IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username = N'customer01')
    EXEC dbo.usp_User_Create @Username = N'customer01', @Password = N'Customer@123',
         @FullName = N'Phạm Minh Khách', @Email = N'customer01@gmail.com', @Phone = N'0912000001', @RoleName = N'Customer';
IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username = N'customer02')
    EXEC dbo.usp_User_Create @Username = N'customer02', @Password = N'Customer@123',
         @FullName = N'Hoàng Thị Mua', @Email = N'customer02@gmail.com', @Phone = N'0912000002', @RoleName = N'Customer';
GO


-- NHIỆM VỤ 5: KIỂM TRA VÀ KIỂM THỬ.
-- Chạy từng phần 5.1 -> 5.3 theo thứ tự. Kết quả hiển thị ở bảng #TestResult (cột Result = PASS/FAIL).
-- Các test có thay đổi dữ liệu (khóa/mở khóa, gán vai trò) đều được trả về trạng thái ban đầu ở cuối mỗi test.

IF OBJECT_ID('tempdb..#TestResult') IS NOT NULL DROP TABLE #TestResult;
IF OBJECT_ID('tempdb..#Login')      IS NOT NULL DROP TABLE #Login;

CREATE TABLE #TestResult (
    TestNo      VARCHAR(10)   NOT NULL,
    Description NVARCHAR(200) NOT NULL,
    Expected    NVARCHAR(50)  NOT NULL,
    Actual      NVARCHAR(50)  NULL,
    Result      AS (CASE WHEN Expected = Actual THEN 'PASS' ELSE 'FAIL' END)
);

CREATE TABLE #Login (
    ResultCode INT, Message NVARCHAR(200), UserID INT,
    Username NVARCHAR(50), FullName NVARCHAR(100), RoleNames NVARCHAR(500)
);
GO

-- 5.1. Kiểm tra chức năng đăng nhập.
DELETE FROM #Login;
INSERT INTO #Login EXEC dbo.usp_User_Login @Username = N'admin', @Password = N'Admin@123';
INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
SELECT '5.1.1', N'Đăng nhập đúng tên và mật khẩu -> ResultCode = 1', N'1', CAST(ResultCode AS NVARCHAR(10)) FROM #Login;

INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
SELECT '5.1.2', N'Đăng nhập thành công trả về vai trò Admin', N'Admin', RoleNames FROM #Login;

DELETE FROM #Login;
INSERT INTO #Login EXEC dbo.usp_User_Login @Username = N'admin', @Password = N'SaiMatKhau';
INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
SELECT '5.1.3', N'Sai mật khẩu -> ResultCode = 0', N'0', CAST(ResultCode AS NVARCHAR(10)) FROM #Login;

DELETE FROM #Login;
INSERT INTO #Login EXEC dbo.usp_User_Login @Username = N'khong_ton_tai', @Password = N'Admin@123';
INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
SELECT '5.1.4', N'Tên đăng nhập không tồn tại -> ResultCode = 0', N'0', CAST(ResultCode AS NVARCHAR(10)) FROM #Login;

-- Test tạo tài khoản trùng username (phải báo lỗi 50004).
BEGIN TRY
    EXEC dbo.usp_User_Create @Username = N'admin', @Password = N'Abc12345', @FullName = N'Trùng tên', @RoleName = N'Sales';
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.1.5', N'Tạo tài khoản trùng username phải bị chặn', N'50004', N'NO ERROR');
END TRY
BEGIN CATCH
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.1.5', N'Tạo tài khoản trùng username phải bị chặn', N'50004', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
END CATCH;

-- Test email sai định dạng (50011) và số điện thoại sai định dạng (50012).
BEGIN TRY
    EXEC dbo.usp_User_Create @Username = N'tester01', @Password = N'Abc12345', @FullName = N'Test Email',
         @Email = N'khong-hop-le', @RoleName = N'Sales';
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.1.6', N'Email sai định dạng phải bị chặn', N'50011', N'NO ERROR');
END TRY
BEGIN CATCH
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.1.6', N'Email sai định dạng phải bị chặn', N'50011', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
END CATCH;

BEGIN TRY
    EXEC dbo.usp_User_Create @Username = N'tester01', @Password = N'Abc12345', @FullName = N'Test Phone',
         @Phone = N'abc', @RoleName = N'Sales';
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.1.7', N'Số điện thoại sai định dạng phải bị chặn', N'50012', N'NO ERROR');
END TRY
BEGIN CATCH
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.1.7', N'Số điện thoại sai định dạng phải bị chặn', N'50012', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
END CATCH;

SELECT * FROM #TestResult WHERE TestNo LIKE '5.1.%' ORDER BY TestNo;
GO

-- 5.2. Kiểm tra chức năng phân quyền.
DECLARE @Admin INT    = (SELECT UserID FROM dbo.Users WHERE Username = N'admin');
DECLARE @Manager INT  = (SELECT UserID FROM dbo.Users WHERE Username = N'manager01');
DECLARE @Sales INT    = (SELECT UserID FROM dbo.Users WHERE Username = N'sales01');
DECLARE @Customer INT = (SELECT UserID FROM dbo.Users WHERE Username = N'customer01');

INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES
    ('5.2.1', N'Admin có quyền USER_MANAGE',            N'1', CAST(dbo.fn_HasPermission(@Admin,    'USER_MANAGE')    AS NVARCHAR(1))),
    ('5.2.2', N'Admin có quyền SETTING_MANAGE',         N'1', CAST(dbo.fn_HasPermission(@Admin,    'SETTING_MANAGE') AS NVARCHAR(1))),
    ('5.2.3', N'Manager có quyền REPORT_VIEW',          N'1', CAST(dbo.fn_HasPermission(@Manager,  'REPORT_VIEW')    AS NVARCHAR(1))),
    ('5.2.4', N'Manager KHÔNG có quyền USER_MANAGE',    N'0', CAST(dbo.fn_HasPermission(@Manager,  'USER_MANAGE')    AS NVARCHAR(1))),
    ('5.2.5', N'Sales có quyền ORDER_CREATE',           N'1', CAST(dbo.fn_HasPermission(@Sales,    'ORDER_CREATE')   AS NVARCHAR(1))),
    ('5.2.6', N'Sales KHÔNG có quyền REPORT_VIEW',      N'0', CAST(dbo.fn_HasPermission(@Sales,    'REPORT_VIEW')    AS NVARCHAR(1))),
    ('5.2.7', N'Customer có quyền PRODUCT_VIEW',        N'1', CAST(dbo.fn_HasPermission(@Customer, 'PRODUCT_VIEW')   AS NVARCHAR(1))),
    ('5.2.8', N'Customer KHÔNG có quyền PAYMENT_PROCESS', N'0', CAST(dbo.fn_HasPermission(@Customer, 'PAYMENT_PROCESS') AS NVARCHAR(1)));

-- Gán thêm vai trò Manager cho sales01 -> có quyền REPORT_VIEW; gỡ ra -> mất quyền.
EXEC dbo.usp_User_AssignRole @UserID = @Sales, @RoleName = N'Manager';
INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
VALUES ('5.2.9', N'Sales được gán thêm Manager -> có REPORT_VIEW', N'1', CAST(dbo.fn_HasPermission(@Sales, 'REPORT_VIEW') AS NVARCHAR(1)));

EXEC dbo.usp_User_RemoveRole @UserID = @Sales, @RoleName = N'Manager';
INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
VALUES ('5.2.10', N'Gỡ vai trò Manager -> mất REPORT_VIEW', N'0', CAST(dbo.fn_HasPermission(@Sales, 'REPORT_VIEW') AS NVARCHAR(1)));

-- Số quyền của từng vai trò (xem bằng mắt): Admin = 20, Manager = 17, Sales = 9, Customer = 2.
SELECT r.RoleName, COUNT(rp.PermissionID) AS SoQuyen
FROM dbo.Roles r LEFT JOIN dbo.RolePermissions rp ON rp.RoleID = r.RoleID
GROUP BY r.RoleName ORDER BY SoQuyen DESC;

EXEC dbo.usp_User_GetPermissions @UserID = @Sales;

SELECT * FROM #TestResult WHERE TestNo LIKE '5.2.%' ORDER BY LEN(TestNo), TestNo;
GO

-- 5.3. Kiểm tra trường hợp tài khoản bị khóa.
DECLARE @Admin INT  = (SELECT UserID FROM dbo.Users WHERE Username = N'admin');
DECLARE @Sales2 INT = (SELECT UserID FROM dbo.Users WHERE Username = N'sales02');

-- (a) Admin khóa sales02 -> đăng nhập đúng mật khẩu vẫn bị từ chối (-1), không có quyền.
EXEC dbo.usp_User_Lock @UserID = @Sales2;

DELETE FROM #Login;
INSERT INTO #Login EXEC dbo.usp_User_Login @Username = N'sales02', @Password = N'Sales@123';
INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
SELECT '5.3.1', N'Tài khoản bị khóa đăng nhập đúng mật khẩu -> ResultCode = -1', N'-1', CAST(ResultCode AS NVARCHAR(10)) FROM #Login;

INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
VALUES ('5.3.2', N'Tài khoản bị khóa không có quyền nào', N'0', CAST(dbo.fn_HasPermission(@Sales2, 'ORDER_CREATE') AS NVARCHAR(1)));

-- (b) Mở khóa -> đăng nhập lại được.
EXEC dbo.usp_User_Unlock @UserID = @Sales2;
DELETE FROM #Login;
INSERT INTO #Login EXEC dbo.usp_User_Login @Username = N'sales02', @Password = N'Sales@123';
INSERT INTO #TestResult (TestNo, Description, Expected, Actual)
SELECT '5.3.3', N'Sau khi mở khóa đăng nhập lại -> ResultCode = 1', N'1', CAST(ResultCode AS NVARCHAR(10)) FROM #Login;

-- (c) Không cho khóa Admin hoạt động duy nhất.
BEGIN TRY
    EXEC dbo.usp_User_Lock @UserID = @Admin;
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.3.4', N'Khóa Admin duy nhất phải bị chặn', N'50009', N'NO ERROR');
END TRY
BEGIN CATCH
    INSERT INTO #TestResult (TestNo, Description, Expected, Actual) VALUES ('5.3.4', N'Khóa Admin duy nhất phải bị chặn', N'50009', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
END CATCH;

SELECT * FROM #TestResult WHERE TestNo LIKE '5.3.%' ORDER BY TestNo;

-- Tổng hợp toàn bộ kết quả kiểm thử của Thành viên 1.
SELECT Result, COUNT(*) AS SoTest FROM #TestResult GROUP BY Result;
GO

DROP TABLE #Login;
DROP TABLE #TestResult;
GO

-- =====================================================
-- THÀNH VIÊN 2: QUẢN LÝ SẢN PHẨM VÀ KHUYẾN MÃI
-- =====================================================

-- NHIỆM VỤ 1: TẠO CÁC BẢNG SẢN PHẨM VÀ DANH MỤC.
-- (Các ràng buộc khai báo ngay trong CREATE TABLE; nhiệm vụ 3 bổ sung cho CSDL đã tạo từ bản cũ.)

-- 1.1. Tạo bảng Categories (Lưu danh mục sản phẩm).
IF OBJECT_ID(N'dbo.Categories', N'U') IS NULL
CREATE TABLE dbo.Categories
(
    CategoryID   INT IDENTITY(1,1) NOT NULL,
    CategoryName NVARCHAR(100)     NOT NULL,
    Description  NVARCHAR(500)     NULL,
    CreatedAt    DATETIME2(0)      NOT NULL CONSTRAINT DF_Categories_CreatedAt DEFAULT SYSDATETIME(),
    UpdatedAt    DATETIME2(0)      NULL,

    CONSTRAINT PK_Categories PRIMARY KEY (CategoryID),
    CONSTRAINT UQ_Categories_CategoryName UNIQUE (CategoryName),
    CONSTRAINT CK_Categories_CategoryName CHECK (LEN(LTRIM(RTRIM(CategoryName))) > 0)
);
GO

-- 1.2. Tạo bảng Products (Lưu thông tin sản phẩm).
-- StockQuantity = số tồn hiện tại DUY NHẤT (chỉ đổi qua SP của TV3/TV5). MinStockLevel = ngưỡng cảnh báo sắp hết.
IF OBJECT_ID(N'dbo.Products', N'U') IS NULL
CREATE TABLE dbo.Products
(
    ProductID     INT IDENTITY(1,1) NOT NULL,
    SKU           NVARCHAR(50)      NOT NULL,
    ProductName   NVARCHAR(200)     NOT NULL,
    CategoryID    INT               NOT NULL,
    Unit          NVARCHAR(50)      NULL,
    PurchasePrice DECIMAL(18,2)     NOT NULL CONSTRAINT DF_Products_PurchasePrice DEFAULT 0,
    SellingPrice  DECIMAL(18,2)     NOT NULL CONSTRAINT DF_Products_SellingPrice  DEFAULT 0,
    StockQuantity INT               NOT NULL CONSTRAINT DF_Products_StockQuantity DEFAULT 0,
    MinStockLevel INT               NOT NULL CONSTRAINT DF_Products_MinStockLevel DEFAULT 10,
    Description   NVARCHAR(500)     NULL,
    ImageURL      NVARCHAR(500)     NULL,
    IsActive      BIT               NOT NULL CONSTRAINT DF_Products_IsActive      DEFAULT 1,
    CreatedAt     DATETIME2(0)      NOT NULL CONSTRAINT DF_Products_CreatedAt     DEFAULT SYSDATETIME(),
    UpdatedAt     DATETIME2(0)      NULL,

    CONSTRAINT PK_Products PRIMARY KEY (ProductID),
    CONSTRAINT UQ_Products_SKU UNIQUE (SKU),
    CONSTRAINT FK_Products_Categories FOREIGN KEY (CategoryID) REFERENCES dbo.Categories(CategoryID),
    CONSTRAINT CK_Products_SKU           CHECK (LEN(LTRIM(RTRIM(SKU))) > 0),
    CONSTRAINT CK_Products_ProductName   CHECK (LEN(LTRIM(RTRIM(ProductName))) > 0),
    CONSTRAINT CK_Products_PurchasePrice CHECK (PurchasePrice >= 0),
    CONSTRAINT CK_Products_SellingPrice  CHECK (SellingPrice >= 0),
    CONSTRAINT CK_Products_StockQuantity CHECK (StockQuantity >= 0),
    CONSTRAINT CK_Products_MinStockLevel CHECK (MinStockLevel >= 0)
);
GO

-- NHIỆM VỤ 2: TẠO CÁC BẢNG KHUYẾN MÃI.
-- 2.1. Tạo bảng Promotions (Lưu chương trình khuyến mãi).
-- Khuyến mãi theo 2 hình thức: giảm giá theo % (Percentage) hoặc giảm số tiền cố định (FixedAmount).
IF OBJECT_ID(N'dbo.Promotions', N'U') IS NULL
CREATE TABLE dbo.Promotions
(
    PromotionID   INT IDENTITY(1,1) NOT NULL,
    PromotionName NVARCHAR(200)     NOT NULL,
    Description   NVARCHAR(500)     NULL,
    DiscountType  NVARCHAR(20)      NOT NULL,
    DiscountValue DECIMAL(18,2)     NOT NULL,
    StartDate     DATETIME2(0)      NOT NULL,
    EndDate       DATETIME2(0)      NOT NULL,
    IsActive      BIT               NOT NULL CONSTRAINT DF_Promotions_IsActive  DEFAULT 1,
    CreatedAt     DATETIME2(0)      NOT NULL CONSTRAINT DF_Promotions_CreatedAt DEFAULT SYSDATETIME(),
    UpdatedAt     DATETIME2(0)      NULL,

    CONSTRAINT PK_Promotions PRIMARY KEY (PromotionID),
    CONSTRAINT CK_Promotions_Name CHECK (LEN(LTRIM(RTRIM(PromotionName))) > 0),
    CONSTRAINT CK_Promotions_DiscountType CHECK (DiscountType IN (N'Percentage', N'FixedAmount')),
    CONSTRAINT CK_Promotions_DiscountValue CHECK (DiscountValue > 0),
    CONSTRAINT CK_Promotions_DiscountPercentage CHECK (DiscountType <> N'Percentage' OR DiscountValue <= 100),
    CONSTRAINT CK_Promotions_Date CHECK (EndDate > StartDate)
);
GO

-- 2.2. Tạo bảng PromotionProducts (Liên kết sản phẩm với khuyến mãi).
IF OBJECT_ID(N'dbo.PromotionProducts', N'U') IS NULL
CREATE TABLE dbo.PromotionProducts
(
    PromotionID INT          NOT NULL,
    ProductID   INT          NOT NULL,
    CreatedAt   DATETIME2(0) NOT NULL CONSTRAINT DF_PromotionProducts_CreatedAt DEFAULT SYSDATETIME(),

    CONSTRAINT PK_PromotionProducts PRIMARY KEY (PromotionID, ProductID),
    CONSTRAINT FK_PromotionProducts_Promotions FOREIGN KEY (PromotionID) REFERENCES dbo.Promotions(PromotionID),
    CONSTRAINT FK_PromotionProducts_Products   FOREIGN KEY (ProductID)   REFERENCES dbo.Products(ProductID)
);
GO

-- NHIỆM VỤ 3: THIẾT LẬP CÁC RÀNG BUỘC DỮ LIỆU.
-- 3.1 -> 3.5: khóa chính, khóa ngoại, UNIQUE SKU, kiểm tra giá, kiểm tra khuyến mãi đã khai báo trong CREATE TABLE ở trên.
-- Phần dưới chỉ bổ sung cho CSDL đã được tạo từ bản script cũ (thiếu MinStockLevel / UNIQUE tên danh mục).
IF COL_LENGTH(N'dbo.Products', N'MinStockLevel') IS NULL
    ALTER TABLE dbo.Products ADD MinStockLevel INT NOT NULL CONSTRAINT DF_Products_MinStockLevel DEFAULT 10;
GO
IF OBJECT_ID(N'dbo.CK_Products_MinStockLevel', N'C') IS NULL
    ALTER TABLE dbo.Products ADD CONSTRAINT CK_Products_MinStockLevel CHECK (MinStockLevel >= 0);
IF OBJECT_ID(N'dbo.UQ_Categories_CategoryName', N'UQ') IS NULL
    ALTER TABLE dbo.Categories ADD CONSTRAINT UQ_Categories_CategoryName UNIQUE (CategoryName);
GO


-- NHIỆM VỤ 4: TẠO CÁC STORED PROCEDURE.
-- Mã lỗi TV2: 51001 giá/tồn/mức tồn âm | 51002 danh mục không tồn tại | 51003 SKU đã tồn tại
--             51004-51006 tương tự khi cập nhật | 51007 không tìm thấy sản phẩm cần cập nhật
--             51008 không tìm thấy sản phẩm cần ngừng kinh doanh | 51009 loại giảm giá sai
--             51010 giá trị giảm giá sai | 51011 thời gian khuyến mãi sai | 51012 không tìm thấy khuyến mãi
--             51013 khuyến mãi không tồn tại | 51014 sản phẩm không tồn tại
--             51015 SKU/tên sản phẩm trống | 51016 tên khuyến mãi trống

-- 4.1. Tạo Stored Procedure thêm sản phẩm.
-- @StockQuantity là tồn đầu kỳ khi tạo sản phẩm; các lần thay đổi sau phải đi qua SP của TV3/TV5.
CREATE OR ALTER PROCEDURE dbo.usp_Product_Add
    @SKU           NVARCHAR(50),
    @ProductName   NVARCHAR(200),
    @CategoryID    INT,
    @Unit          NVARCHAR(50)  = NULL,
    @PurchasePrice DECIMAL(18,2) = 0,
    @SellingPrice  DECIMAL(18,2) = 0,
    @StockQuantity INT           = 0,
    @Description   NVARCHAR(500) = NULL,
    @ImageURL      NVARCHAR(500) = NULL,
    @MinStockLevel INT           = 10
AS
BEGIN
    SET NOCOUNT ON;

    SET @SKU         = LTRIM(RTRIM(@SKU));
    SET @ProductName = LTRIM(RTRIM(@ProductName));

    IF @SKU IS NULL OR @SKU = N'' OR @ProductName IS NULL OR @ProductName = N''
        THROW 51015, N'Mã SKU và tên sản phẩm không được để trống.', 1;
    IF @PurchasePrice < 0 OR @SellingPrice < 0 OR @StockQuantity < 0 OR ISNULL(@MinStockLevel, 0) < 0
        THROW 51001, N'Giá, số lượng tồn và mức tồn tối thiểu không được âm.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Categories WHERE CategoryID = @CategoryID)
        THROW 51002, N'Danh mục sản phẩm không tồn tại.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Products WHERE SKU = @SKU)
        THROW 51003, N'Mã SKU đã tồn tại.', 1;

    INSERT dbo.Products
        (SKU, ProductName, CategoryID, Unit, PurchasePrice, SellingPrice,
         StockQuantity, MinStockLevel, Description, ImageURL)
    VALUES
        (@SKU, @ProductName, @CategoryID, @Unit, @PurchasePrice, @SellingPrice,
         @StockQuantity, ISNULL(@MinStockLevel, 10), @Description, @ImageURL);

    SELECT CONVERT(INT, SCOPE_IDENTITY()) AS ProductID;
END;
GO

-- 4.2. Tạo Stored Procedure cập nhật sản phẩm.
-- KHÔNG sửa StockQuantity (tồn kho chỉ đổi qua nhập hàng / điều chỉnh kho / bán hàng).
-- @MinStockLevel = NULL nghĩa là giữ nguyên.
CREATE OR ALTER PROCEDURE dbo.usp_Product_Update
    @ProductID     INT,
    @SKU           NVARCHAR(50),
    @ProductName   NVARCHAR(200),
    @CategoryID    INT,
    @Unit          NVARCHAR(50)  = NULL,
    @PurchasePrice DECIMAL(18,2) = 0,
    @SellingPrice  DECIMAL(18,2) = 0,
    @Description   NVARCHAR(500) = NULL,
    @ImageURL      NVARCHAR(500) = NULL,
    @IsActive      BIT           = 1,
    @MinStockLevel INT           = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SET @SKU         = LTRIM(RTRIM(@SKU));
    SET @ProductName = LTRIM(RTRIM(@ProductName));

    IF @SKU IS NULL OR @SKU = N'' OR @ProductName IS NULL OR @ProductName = N''
        THROW 51015, N'Mã SKU và tên sản phẩm không được để trống.', 1;
    IF @PurchasePrice < 0 OR @SellingPrice < 0 OR ISNULL(@MinStockLevel, 0) < 0
        THROW 51004, N'Giá và mức tồn tối thiểu không được âm.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Categories WHERE CategoryID = @CategoryID)
        THROW 51005, N'Danh mục sản phẩm không tồn tại.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Products WHERE SKU = @SKU AND ProductID <> @ProductID)
        THROW 51006, N'Mã SKU đã được sản phẩm khác sử dụng.', 1;

    UPDATE dbo.Products
    SET SKU           = @SKU,
        ProductName   = @ProductName,
        CategoryID    = @CategoryID,
        Unit          = @Unit,
        PurchasePrice = @PurchasePrice,
        SellingPrice  = @SellingPrice,
        MinStockLevel = ISNULL(@MinStockLevel, MinStockLevel),
        Description   = @Description,
        ImageURL      = @ImageURL,
        IsActive      = @IsActive,
        UpdatedAt     = SYSDATETIME()
    WHERE ProductID = @ProductID;

    IF @@ROWCOUNT = 0
        THROW 51007, N'Không tìm thấy sản phẩm cần cập nhật.', 1;
END;
GO

-- 4.3. Tạo Stored Procedure ngừng kinh doanh sản phẩm (xóa mềm).
CREATE OR ALTER PROCEDURE dbo.usp_Product_Deactivate
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE dbo.Products
    SET IsActive  = 0,
        UpdatedAt = SYSDATETIME()
    WHERE ProductID = @ProductID;

    IF @@ROWCOUNT = 0
        THROW 51008, N'Không tìm thấy sản phẩm cần ngừng kinh doanh.', 1;
END;
GO

-- 4.4. Tạo Stored Procedure tìm kiếm sản phẩm theo tên, SKU và danh mục.
CREATE OR ALTER PROCEDURE dbo.usp_Product_Search
    @Keyword         NVARCHAR(200) = NULL,
    @CategoryID      INT           = NULL,
    @IncludeInactive BIT           = 0
AS
BEGIN
    SET NOCOUNT ON;

    SET @Keyword = NULLIF(LTRIM(RTRIM(@Keyword)), N'');

    SELECT p.ProductID, p.SKU, p.ProductName, p.CategoryID, c.CategoryName,
           p.Unit, p.PurchasePrice, p.SellingPrice, p.StockQuantity, p.MinStockLevel,
           p.Description, p.ImageURL, p.IsActive, p.CreatedAt, p.UpdatedAt
    FROM dbo.Products AS p
    INNER JOIN dbo.Categories AS c ON c.CategoryID = p.CategoryID
    WHERE (@IncludeInactive = 1 OR p.IsActive = 1)
      AND (@CategoryID IS NULL OR p.CategoryID = @CategoryID)
      AND (@Keyword IS NULL
           OR p.ProductName LIKE N'%' + @Keyword + N'%'
           OR p.SKU LIKE N'%' + @Keyword + N'%'
           OR c.CategoryName LIKE N'%' + @Keyword + N'%')
    ORDER BY p.ProductName;
END;
GO

-- 4.5. Tạo Stored Procedure quản lý khuyến mãi (@PromotionID = NULL: thêm mới, có giá trị: cập nhật).
CREATE OR ALTER PROCEDURE dbo.usp_Promotion_Save
    @PromotionName NVARCHAR(200),
    @DiscountType  NVARCHAR(20),
    @DiscountValue DECIMAL(18,2),
    @StartDate     DATETIME2(0),
    @EndDate       DATETIME2(0),
    @Description   NVARCHAR(500) = NULL,
    @IsActive      BIT           = 1,
    @PromotionID   INT           = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SET @PromotionName = LTRIM(RTRIM(@PromotionName));

    IF @PromotionName IS NULL OR @PromotionName = N''
        THROW 51016, N'Tên chương trình khuyến mãi không được để trống.', 1;
    IF @DiscountType NOT IN (N'Percentage', N'FixedAmount')
        THROW 51009, N'Loại giảm giá phải là Percentage hoặc FixedAmount.', 1;
    IF @DiscountValue <= 0 OR (@DiscountType = N'Percentage' AND @DiscountValue > 100)
        THROW 51010, N'Giá trị giảm giá không hợp lệ.', 1;
    IF @EndDate <= @StartDate
        THROW 51011, N'Thời điểm kết thúc phải sau thời điểm bắt đầu.', 1;

    IF @PromotionID IS NULL
    BEGIN
        INSERT dbo.Promotions
            (PromotionName, Description, DiscountType, DiscountValue, StartDate, EndDate, IsActive)
        VALUES
            (@PromotionName, @Description, @DiscountType, @DiscountValue, @StartDate, @EndDate, @IsActive);

        SET @PromotionID = CONVERT(INT, SCOPE_IDENTITY());
    END
    ELSE
    BEGIN
        UPDATE dbo.Promotions
        SET PromotionName = @PromotionName,
            Description   = @Description,
            DiscountType  = @DiscountType,
            DiscountValue = @DiscountValue,
            StartDate     = @StartDate,
            EndDate       = @EndDate,
            IsActive      = @IsActive,
            UpdatedAt     = SYSDATETIME()
        WHERE PromotionID = @PromotionID;

        IF @@ROWCOUNT = 0
            THROW 51012, N'Không tìm thấy chương trình khuyến mãi.', 1;
    END;

    SELECT @PromotionID AS PromotionID;
END;
GO

-- Gán (@Assign = 1) hoặc gỡ (@Assign = 0) một sản phẩm khỏi chương trình khuyến mãi.
CREATE OR ALTER PROCEDURE dbo.usp_Promotion_AssignProduct
    @PromotionID INT,
    @ProductID   INT,
    @Assign      BIT = 1
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Promotions WHERE PromotionID = @PromotionID)
        THROW 51013, N'Chương trình khuyến mãi không tồn tại.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Products WHERE ProductID = @ProductID)
        THROW 51014, N'Sản phẩm không tồn tại.', 1;

    IF @Assign = 1
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM dbo.PromotionProducts WHERE PromotionID = @PromotionID AND ProductID = @ProductID)
            INSERT dbo.PromotionProducts (PromotionID, ProductID) VALUES (@PromotionID, @ProductID);
    END
    ELSE
    BEGIN
        DELETE dbo.PromotionProducts WHERE PromotionID = @PromotionID AND ProductID = @ProductID;
    END;
END;
GO


-- NHIỆM VỤ 5: TẠO VIEW VÀ DỮ LIỆU MẪU.

-- 5.1. Tạo View danh sách sản phẩm.
CREATE OR ALTER VIEW dbo.vw_ProductList
AS
    SELECT p.ProductID, p.SKU, p.ProductName, p.CategoryID, c.CategoryName,
           p.Unit, p.PurchasePrice, p.SellingPrice, p.StockQuantity, p.MinStockLevel,
           p.IsActive, p.CreatedAt, p.UpdatedAt
    FROM dbo.Products AS p
    INNER JOIN dbo.Categories AS c ON c.CategoryID = p.CategoryID;
GO

-- 5.2. Tạo View danh mục sản phẩm (kèm số sản phẩm đang kinh doanh).
CREATE OR ALTER VIEW dbo.vw_CategoryProductSummary
AS
    SELECT c.CategoryID, c.CategoryName, c.Description,
           COUNT(p.ProductID) AS ActiveProductCount
    FROM dbo.Categories AS c
    LEFT JOIN dbo.Products AS p
        ON p.CategoryID = c.CategoryID AND p.IsActive = 1
    GROUP BY c.CategoryID, c.CategoryName, c.Description;
GO

-- 5.3. Thêm dữ liệu mẫu danh mục sản phẩm.
INSERT dbo.Categories (CategoryName, Description)
SELECT v.CategoryName, v.Description
FROM (VALUES
    (N'Điện thoại', N'Điện thoại và phụ kiện di động'),
    (N'Máy tính', N'Máy tính, laptop và thiết bị ngoại vi'),
    (N'Gia dụng', N'Thiết bị gia dụng'),
    (N'Phụ kiện', N'Phụ kiện công nghệ'),
    (N'Văn phòng phẩm', N'Dụng cụ và vật tư văn phòng')
) AS v(CategoryName, Description)
WHERE NOT EXISTS
    (SELECT 1 FROM dbo.Categories AS c WHERE c.CategoryName = v.CategoryName);
GO

-- 5.4. Thêm 20 sản phẩm mẫu.
INSERT dbo.Products
    (SKU, ProductName, CategoryID, Unit, PurchasePrice, SellingPrice,
     StockQuantity, Description)
SELECT v.SKU, v.ProductName, c.CategoryID, v.Unit, v.PurchasePrice,
       v.SellingPrice, v.StockQuantity, v.Description
FROM (VALUES
    (N'PHONE-001', N'iPhone 15 128GB', N'Điện thoại', N'Cái', 16500000, 19990000, 12, N'Điện thoại thông minh'),
    (N'PHONE-002', N'Samsung Galaxy A55', N'Điện thoại', N'Cái', 8500000, 10490000, 18, N'Điện thoại Android'),
    (N'PHONE-003', N'Xiaomi Redmi Note 13', N'Điện thoại', N'Cái', 4200000, 5490000, 25, N'Điện thoại phổ thông'),
    (N'PHONE-004', N'OPPO Reno 11F', N'Điện thoại', N'Cái', 6500000, 7990000, 10, N'Điện thoại Android'),
    (N'PHONE-005', N'Google Pixel 8a', N'Điện thoại', N'Cái', 9500000, 11990000, 7, N'Điện thoại Google'),
    (N'PC-001', N'Dell Inspiron 15', N'Máy tính', N'Cái', 12500000, 14990000, 8, N'Laptop văn phòng'),
    (N'PC-002', N'HP Pavilion 14', N'Máy tính', N'Cái', 14500000, 16990000, 6, N'Laptop văn phòng'),
    (N'PC-003', N'Lenovo IdeaPad Slim 3', N'Máy tính', N'Cái', 10500000, 12990000, 9, N'Laptop học tập'),
    (N'PC-004', N'Logitech K380', N'Máy tính', N'Cái', 650000, 890000, 30, N'Bàn phím không dây'),
    (N'PC-005', N'Logitech M331', N'Máy tính', N'Cái', 350000, 490000, 35, N'Chuột không dây'),
    (N'HOME-001', N'Nồi chiên không dầu 5L', N'Gia dụng', N'Cái', 1500000, 1990000, 14, N'Nồi chiên dung tích 5 lít'),
    (N'HOME-002', N'Máy lọc không khí mini', N'Gia dụng', N'Cái', 1800000, 2390000, 11, N'Máy lọc không khí'),
    (N'HOME-003', N'Ấm siêu tốc inox 1.8L', N'Gia dụng', N'Cái', 300000, 450000, 22, N'Ấm đun nước'),
    (N'HOME-004', N'Máy xay sinh tố 600W', N'Gia dụng', N'Cái', 700000, 990000, 13, N'Máy xay gia đình'),
    (N'HOME-005', N'Quạt đứng 5 cánh', N'Gia dụng', N'Cái', 550000, 790000, 16, N'Quạt điện'),
    (N'ACC-001', N'Tai nghe Bluetooth', N'Phụ kiện', N'Cái', 420000, 650000, 28, N'Tai nghe không dây'),
    (N'ACC-002', N'Cáp USB-C 1m', N'Phụ kiện', N'Sợi', 70000, 120000, 50, N'Cáp sạc USB-C'),
    (N'ACC-003', N'Sạc nhanh 30W', N'Phụ kiện', N'Cái', 250000, 390000, 32, N'Củ sạc nhanh'),
    (N'OFF-001', N'Giấy in A4 80gsm', N'Văn phòng phẩm', N'Ream', 65000, 85000, 40, N'Giấy in 500 tờ'),
    (N'OFF-002', N'Bút bi xanh (hộp 20)', N'Văn phòng phẩm', N'Hộp', 50000, 75000, 45, N'Bút bi mực xanh')
) AS v(SKU, ProductName, CategoryName, Unit, PurchasePrice,
       SellingPrice, StockQuantity, Description)
INNER JOIN dbo.Categories AS c ON c.CategoryName = v.CategoryName
WHERE NOT EXISTS (SELECT 1 FROM dbo.Products AS p WHERE p.SKU = v.SKU);
GO

-- 5.5. Thêm dữ liệu chương trình khuyến mãi: 2 đang áp dụng, 1 đã hết hạn, 1 sắp diễn ra (để kiểm thử 6.3).
INSERT dbo.Promotions
    (PromotionName, Description, DiscountType, DiscountValue, StartDate, EndDate, IsActive)
SELECT v.PromotionName, v.Description, v.DiscountType, v.DiscountValue,
       v.StartDate, v.EndDate, 1
FROM (VALUES
    (N'Giảm giá mùa mua sắm', N'Giảm 10% một số sản phẩm', N'Percentage',
     CONVERT(DECIMAL(18,2), 10), DATEADD(DAY, -7, SYSDATETIME()), DATEADD(DAY, 30, SYSDATETIME())),
    (N'Ưu đãi phụ kiện', N'Giảm 50000 đồng', N'FixedAmount',
     CONVERT(DECIMAL(18,2), 50000), DATEADD(DAY, -3, SYSDATETIME()), DATEADD(DAY, 14, SYSDATETIME())),
    (N'Khuyến mãi cuối năm (đã hết hạn)', N'Giảm 15% - chương trình đã kết thúc', N'Percentage',
     CONVERT(DECIMAL(18,2), 15), DATEADD(DAY, -60, SYSDATETIME()), DATEADD(DAY, -30, SYSDATETIME())),
    (N'Khuyến mãi sắp diễn ra', N'Giảm 100000 đồng - chưa bắt đầu', N'FixedAmount',
     CONVERT(DECIMAL(18,2), 100000), DATEADD(DAY, 10, SYSDATETIME()), DATEADD(DAY, 40, SYSDATETIME()))
) AS v(PromotionName, Description, DiscountType, DiscountValue, StartDate, EndDate)
WHERE NOT EXISTS
    (SELECT 1 FROM dbo.Promotions AS p WHERE p.PromotionName = v.PromotionName);
GO

INSERT dbo.PromotionProducts (PromotionID, ProductID)
SELECT p.PromotionID, pr.ProductID
FROM dbo.Promotions AS p
INNER JOIN dbo.Products AS pr
    ON (p.PromotionName = N'Giảm giá mùa mua sắm' AND pr.SKU IN (N'PHONE-001', N'PC-001'))
    OR (p.PromotionName = N'Ưu đãi phụ kiện' AND pr.SKU IN (N'ACC-001', N'ACC-003'))
WHERE NOT EXISTS
    (SELECT 1 FROM dbo.PromotionProducts AS pp
     WHERE pp.PromotionID = p.PromotionID AND pp.ProductID = pr.ProductID);
GO

-- NHIỆM VỤ 6: KIỂM TRA VÀ KIỂM THỬ (có PASS/FAIL, không để lại dữ liệu rác: dùng transaction rồi ROLLBACK).
-- Kết quả lưu trong biến bảng @R nên không bị mất khi ROLLBACK.

-- 6.1. Kiểm tra thêm, sửa, tìm kiếm, ngừng kinh doanh sản phẩm và các trường hợp lỗi.
SET NOCOUNT ON;
DECLARE @R TABLE (
    TestNo VARCHAR(10), Description NVARCHAR(200), Expected NVARCHAR(50), Actual NVARCHAR(50),
    Result AS (CASE WHEN Expected = Actual THEN 'PASS' ELSE 'FAIL' END));
DECLARE @Ids TABLE (ProductID INT);
DECLARE @Found TABLE (ProductID INT, SKU NVARCHAR(50), ProductName NVARCHAR(200), CategoryID INT, CategoryName NVARCHAR(100),
                      Unit NVARCHAR(50), PurchasePrice DECIMAL(18,2), SellingPrice DECIMAL(18,2), StockQuantity INT,
                      MinStockLevel INT, Description NVARCHAR(500), ImageURL NVARCHAR(500), IsActive BIT,
                      CreatedAt DATETIME2(0), UpdatedAt DATETIME2(0));
DECLARE @CatID INT = (SELECT TOP (1) CategoryID FROM dbo.Categories ORDER BY CategoryID);
DECLARE @PID INT;

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT @Ids EXEC dbo.usp_Product_Add @SKU = N'TEST-M2-001', @ProductName = N'Sản phẩm kiểm thử',
         @CategoryID = @CatID, @Unit = N'Cái', @PurchasePrice = 100000, @SellingPrice = 150000, @StockQuantity = 1;
    SELECT @PID = MAX(ProductID) FROM @Ids;
    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.1.1', N'Thêm sản phẩm mới thành công', N'1',
            CAST((SELECT COUNT(*) FROM dbo.Products WHERE SKU = N'TEST-M2-001') AS NVARCHAR(10)));

    EXEC dbo.usp_Product_Update @ProductID = @PID, @SKU = N'TEST-M2-001', @ProductName = N'Sản phẩm kiểm thử đã sửa',
         @CategoryID = @CatID, @Unit = N'Cái', @PurchasePrice = 100000, @SellingPrice = 160000;
    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.1.2', N'Cập nhật giá bán thành công', N'160000.00',
            CAST((SELECT SellingPrice FROM dbo.Products WHERE ProductID = @PID) AS NVARCHAR(50)));
    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.1.3', N'Cập nhật sản phẩm KHÔNG làm đổi tồn kho', N'1',
            CAST((SELECT StockQuantity FROM dbo.Products WHERE ProductID = @PID) AS NVARCHAR(10)));

    INSERT @Found EXEC dbo.usp_Product_Search @Keyword = N'TEST-M2-001';
    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.1.4', N'Tìm kiếm theo SKU trả về đúng 1 dòng', N'1', CAST((SELECT COUNT(*) FROM @Found) AS NVARCHAR(10)));

    BEGIN TRY
        EXEC dbo.usp_Product_Add @SKU = N'TEST-M2-001', @ProductName = N'Trùng SKU', @CategoryID = @CatID;
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.5', N'Thêm sản phẩm trùng SKU phải bị chặn', N'51003', N'NO ERROR');
    END TRY
    BEGIN CATCH
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.5', N'Thêm sản phẩm trùng SKU phải bị chặn', N'51003', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
    END CATCH;

    BEGIN TRY
        EXEC dbo.usp_Product_Add @SKU = N'TEST-M2-002', @ProductName = N'Giá âm', @CategoryID = @CatID, @SellingPrice = -1;
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.6', N'Giá bán âm phải bị chặn', N'51001', N'NO ERROR');
    END TRY
    BEGIN CATCH
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.6', N'Giá bán âm phải bị chặn', N'51001', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
    END CATCH;

    EXEC dbo.usp_Product_Deactivate @ProductID = @PID;
    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.1.7', N'Ngừng kinh doanh -> IsActive = 0', N'0',
            CAST((SELECT IsActive FROM dbo.Products WHERE ProductID = @PID) AS NVARCHAR(1)));

    -- 6.3 (kiểm tra dữ liệu khuyến mãi lỗi) chạy cùng transaction.
    BEGIN TRY
        EXEC dbo.usp_Promotion_Save @PromotionName = N'KM sai %', @DiscountType = N'Percentage', @DiscountValue = 150,
             @StartDate = '2030-01-01', @EndDate = '2030-02-01';
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.3.1', N'Giảm giá > 100% phải bị chặn', N'51010', N'NO ERROR');
    END TRY
    BEGIN CATCH
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.3.1', N'Giảm giá > 100% phải bị chặn', N'51010', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
    END CATCH;

    BEGIN TRY
        EXEC dbo.usp_Promotion_Save @PromotionName = N'KM sai ngày', @DiscountType = N'FixedAmount', @DiscountValue = 1000,
             @StartDate = '2030-02-01', @EndDate = '2030-01-01';
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.3.2', N'Ngày kết thúc trước ngày bắt đầu phải bị chặn', N'51011', N'NO ERROR');
    END TRY
    BEGIN CATCH
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.3.2', N'Ngày kết thúc trước ngày bắt đầu phải bị chặn', N'51011', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
    END CATCH;

    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

-- 6.2. Kiểm tra mã SKU bị trùng (UNIQUE đã chặn, truy vấn này phải không có dòng nào).
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.2.1', N'Không có SKU nào bị trùng', N'0',
        CAST((SELECT COUNT(*) FROM (SELECT SKU FROM dbo.Products GROUP BY SKU HAVING COUNT(*) > 1) AS d) AS NVARCHAR(10)));

-- 6.3. Kiểm tra chương trình khuyến mãi hết hạn / chưa bắt đầu (dữ liệu mẫu 5.5 có sẵn mỗi loại 1 chương trình).
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.3.3', N'Có chương trình khuyến mãi đã hết hạn', N'1',
        CASE WHEN EXISTS (SELECT 1 FROM dbo.Promotions WHERE EndDate <= SYSDATETIME()) THEN N'1' ELSE N'0' END);
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.3.4', N'Có chương trình khuyến mãi chưa bắt đầu', N'1',
        CASE WHEN EXISTS (SELECT 1 FROM dbo.Promotions WHERE StartDate > SYSDATETIME()) THEN N'1' ELSE N'0' END);

SELECT * FROM @R ORDER BY TestNo;

SELECT PromotionID, PromotionName, StartDate, EndDate, IsActive,
       CASE WHEN EndDate <= SYSDATETIME()   THEN N'Đã hết hạn'
            WHEN StartDate > SYSDATETIME()  THEN N'Chưa bắt đầu'
            ELSE N'Đang áp dụng' END AS PromotionStatus
FROM dbo.Promotions
ORDER BY StartDate;
GO

-- Xem nhanh dữ liệu và view của thành viên 2.
SELECT * FROM dbo.vw_ProductList ORDER BY CategoryName, ProductName;
SELECT * FROM dbo.vw_CategoryProductSummary ORDER BY CategoryName;
GO

-- =====================================================
-- THÀNH VIÊN 3: QUẢN LÝ KHO VÀ NHẬP HÀNG
-- Mã lỗi TV3: 52001-52099
-- Quy tắc bắt buộc:
--   - Products.StockQuantity là SỐ TỒN HIỆN TẠI DUY NHẤT.
--   - Mọi SP nhập hàng / điều chỉnh / xuất (khi cần) PHẢI ghi StockTransactions
--     VÀ cập nhật Products.StockQuantity trong CÙNG một transaction.
--   - usp_Product_Update (TV2) KHÔNG được đụng đến tồn kho.
-- =====================================================

-- =====================================================
-- NHIỆM VỤ 1: TẠO CÁC BẢNG KHO HÀNG
-- =====================================================

-- 1.1. Bảng Warehouses
IF OBJECT_ID(N'dbo.Warehouses', N'U') IS NULL
CREATE TABLE dbo.Warehouses
(
    WarehouseID   INT IDENTITY(1,1) NOT NULL,
    WarehouseName NVARCHAR(100)     NOT NULL,
    Address       NVARCHAR(255)     NULL,
    Phone         NVARCHAR(15)      NULL,
    IsActive      BIT               NOT NULL CONSTRAINT DF_Warehouses_IsActive DEFAULT 1,
    CreatedAt     DATETIME2(0)      NOT NULL CONSTRAINT DF_Warehouses_CreatedAt DEFAULT SYSDATETIME(),
    UpdatedAt     DATETIME2(0)      NULL,

    CONSTRAINT PK_Warehouses PRIMARY KEY (WarehouseID),
    CONSTRAINT UQ_Warehouses_Name UNIQUE (WarehouseName),
    CONSTRAINT CK_Warehouses_Name CHECK (LEN(LTRIM(RTRIM(WarehouseName))) > 0)
);
GO

-- 1.2. Bảng InventoryStocks (tồn theo từng kho – chỉ dùng để theo dõi chi tiết)
-- Lưu ý: Products.StockQuantity vẫn là nguồn duy nhất được dùng cho bán hàng / báo cáo.
IF OBJECT_ID(N'dbo.InventoryStocks', N'U') IS NULL
CREATE TABLE dbo.InventoryStocks
(
    WarehouseID   INT NOT NULL,
    ProductID     INT NOT NULL,
    Quantity      INT NOT NULL CONSTRAINT DF_InventoryStocks_Quantity DEFAULT 0,
    UpdatedAt     DATETIME2(0) NOT NULL CONSTRAINT DF_InventoryStocks_UpdatedAt DEFAULT SYSDATETIME(),

    CONSTRAINT PK_InventoryStocks PRIMARY KEY (WarehouseID, ProductID),
    CONSTRAINT FK_InventoryStocks_Warehouses FOREIGN KEY (WarehouseID) REFERENCES dbo.Warehouses(WarehouseID),
    CONSTRAINT FK_InventoryStocks_Products   FOREIGN KEY (ProductID)   REFERENCES dbo.Products(ProductID),
    CONSTRAINT CK_InventoryStocks_Quantity   CHECK (Quantity >= 0)
);
GO

-- 1.3. Bảng StockTransactions (lịch sử nhập / xuất / điều chỉnh – bắt buộc)
IF OBJECT_ID(N'dbo.StockTransactions', N'U') IS NULL
CREATE TABLE dbo.StockTransactions
(
    TransactionID   BIGINT IDENTITY(1,1) NOT NULL,
    ProductID       INT             NOT NULL,
    WarehouseID     INT             NULL,               -- NULL = kho mặc định / tổng
    TransactionType NVARCHAR(20)    NOT NULL,           -- IN / OUT / ADJUST
    Quantity        INT             NOT NULL,           -- luôn > 0; chiều được thể hiện bởi TransactionType
    QuantityBefore  INT             NOT NULL,
    QuantityAfter   INT             NOT NULL,
    UnitCost        DECIMAL(18,2)   NULL,               -- giá vốn lúc nhập (nếu có)
    ReferenceType   NVARCHAR(30)    NULL,               -- PurchaseOrder / SalesOrder / Adjustment / Manual
    ReferenceID     INT             NULL,
    Notes           NVARCHAR(500)   NULL,
    CreatedBy       INT             NULL,               -- UserID
    CreatedAt       DATETIME2(0)    NOT NULL CONSTRAINT DF_StockTransactions_CreatedAt DEFAULT SYSDATETIME(),

    CONSTRAINT PK_StockTransactions PRIMARY KEY (TransactionID),
    CONSTRAINT FK_StockTransactions_Products   FOREIGN KEY (ProductID)   REFERENCES dbo.Products(ProductID),
    CONSTRAINT FK_StockTransactions_Warehouses FOREIGN KEY (WarehouseID) REFERENCES dbo.Warehouses(WarehouseID),
    CONSTRAINT FK_StockTransactions_Users      FOREIGN KEY (CreatedBy)   REFERENCES dbo.Users(UserID),
    CONSTRAINT CK_StockTransactions_Type       CHECK (TransactionType IN (N'IN', N'OUT', N'ADJUST')),
    CONSTRAINT CK_StockTransactions_Quantity   CHECK (Quantity > 0)
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_StockTransactions_Product' AND object_id = OBJECT_ID(N'dbo.StockTransactions'))
    CREATE INDEX IX_StockTransactions_Product ON dbo.StockTransactions(ProductID, CreatedAt DESC);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_StockTransactions_Ref' AND object_id = OBJECT_ID(N'dbo.StockTransactions'))
    CREATE INDEX IX_StockTransactions_Ref ON dbo.StockTransactions(ReferenceType, ReferenceID);
GO

-- =====================================================
-- NHIỆM VỤ 2: TẠO CÁC BẢNG NHÀ CUNG CẤP VÀ NHẬP HÀNG
-- =====================================================

-- 2.1. Bảng Suppliers
IF OBJECT_ID(N'dbo.Suppliers', N'U') IS NULL
CREATE TABLE dbo.Suppliers
(
    SupplierID   INT IDENTITY(1,1) NOT NULL,
    SupplierName NVARCHAR(200)     NOT NULL,
    Phone        NVARCHAR(15)      NULL,
    Email        NVARCHAR(100)     NULL,
    Address      NVARCHAR(255)     NULL,
    ContactPerson NVARCHAR(100)    NULL,
    IsActive     BIT               NOT NULL CONSTRAINT DF_Suppliers_IsActive DEFAULT 1,
    CreatedAt    DATETIME2(0)      NOT NULL CONSTRAINT DF_Suppliers_CreatedAt DEFAULT SYSDATETIME(),
    UpdatedAt    DATETIME2(0)      NULL,

    CONSTRAINT PK_Suppliers PRIMARY KEY (SupplierID),
    CONSTRAINT UQ_Suppliers_Name UNIQUE (SupplierName),
    CONSTRAINT CK_Suppliers_Name CHECK (LEN(LTRIM(RTRIM(SupplierName))) > 0),
    CONSTRAINT CK_Suppliers_Email CHECK (Email IS NULL OR Email LIKE N'_%@_%._%')
);
GO

-- 2.2. Bảng PurchaseOrders
IF OBJECT_ID(N'dbo.PurchaseOrders', N'U') IS NULL
CREATE TABLE dbo.PurchaseOrders
(
    PurchaseOrderID INT IDENTITY(1,1) NOT NULL,
    SupplierID      INT               NOT NULL,
    WarehouseID     INT               NULL,
    OrderDate       DATETIME2(0)      NOT NULL CONSTRAINT DF_PurchaseOrders_OrderDate DEFAULT SYSDATETIME(),
    ExpectedDate    DATETIME2(0)      NULL,
    ReceivedDate    DATETIME2(0)      NULL,
    Status          NVARCHAR(20)      NOT NULL CONSTRAINT DF_PurchaseOrders_Status DEFAULT N'Draft',
    TotalAmount     DECIMAL(18,2)     NOT NULL CONSTRAINT DF_PurchaseOrders_TotalAmount DEFAULT 0,
    Note            NVARCHAR(500)     NULL,
    CreatedBy       INT               NULL,
    CreatedAt       DATETIME2(0)      NOT NULL CONSTRAINT DF_PurchaseOrders_CreatedAt DEFAULT SYSDATETIME(),
    UpdatedAt       DATETIME2(0)      NULL,

    CONSTRAINT PK_PurchaseOrders PRIMARY KEY (PurchaseOrderID),
    CONSTRAINT FK_PurchaseOrders_Suppliers  FOREIGN KEY (SupplierID)  REFERENCES dbo.Suppliers(SupplierID),
    CONSTRAINT FK_PurchaseOrders_Warehouses FOREIGN KEY (WarehouseID) REFERENCES dbo.Warehouses(WarehouseID),
    CONSTRAINT FK_PurchaseOrders_Users      FOREIGN KEY (CreatedBy)   REFERENCES dbo.Users(UserID),
    CONSTRAINT CK_PurchaseOrders_Status     CHECK (Status IN (N'Draft', N'Confirmed', N'Received', N'Cancelled')),
    CONSTRAINT CK_PurchaseOrders_TotalAmount CHECK (TotalAmount >= 0)
);
GO

-- 2.3. Bảng PurchaseOrderItems
IF OBJECT_ID(N'dbo.PurchaseOrderItems', N'U') IS NULL
CREATE TABLE dbo.PurchaseOrderItems
(
    PurchaseOrderItemID INT IDENTITY(1,1) NOT NULL,
    PurchaseOrderID     INT               NOT NULL,
    ProductID           INT               NOT NULL,
    Quantity            INT               NOT NULL,
    UnitCost            DECIMAL(18,2)     NOT NULL,
    ReceivedQuantity    INT               NOT NULL CONSTRAINT DF_PurchaseOrderItems_ReceivedQuantity DEFAULT 0,

    CONSTRAINT PK_PurchaseOrderItems PRIMARY KEY (PurchaseOrderItemID),
    CONSTRAINT FK_PurchaseOrderItems_PO      FOREIGN KEY (PurchaseOrderID) REFERENCES dbo.PurchaseOrders(PurchaseOrderID) ON DELETE CASCADE,
    CONSTRAINT FK_PurchaseOrderItems_Product FOREIGN KEY (ProductID)       REFERENCES dbo.Products(ProductID),
    CONSTRAINT UQ_PurchaseOrderItems_PO_Product UNIQUE (PurchaseOrderID, ProductID),
    CONSTRAINT CK_PurchaseOrderItems_Quantity CHECK (Quantity > 0),
    CONSTRAINT CK_PurchaseOrderItems_UnitCost CHECK (UnitCost >= 0),
    CONSTRAINT CK_PurchaseOrderItems_Received CHECK (ReceivedQuantity >= 0 AND ReceivedQuantity <= Quantity)
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_PurchaseOrders_Supplier' AND object_id = OBJECT_ID(N'dbo.PurchaseOrders'))
    CREATE INDEX IX_PurchaseOrders_Supplier ON dbo.PurchaseOrders(SupplierID, OrderDate);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_PurchaseOrders_Status' AND object_id = OBJECT_ID(N'dbo.PurchaseOrders'))
    CREATE INDEX IX_PurchaseOrders_Status ON dbo.PurchaseOrders(Status, OrderDate);
GO

-- =====================================================
-- NHIỆM VỤ 3: THIẾT LẬP RÀNG BUỘC BỔ SUNG (đã khai báo trong CREATE TABLE)
-- =====================================================
-- (Khóa chính, khóa ngoại, CHECK đã được tạo ở trên)

-- =====================================================
-- NHIỆM VỤ 4: STORED PROCEDURE
-- Mã lỗi:
--   52001 Nhà cung cấp không tồn tại / không hợp lệ
--   52002 Tên nhà cung cấp trống hoặc trùng
--   52003 Phiếu nhập không tồn tại
--   52004 Trạng thái phiếu nhập không cho phép thao tác
--   52005 Sản phẩm không tồn tại / không hoạt động
--   52006 Số lượng không hợp lệ
--   52007 Kho không tồn tại
--   52008 Không đủ tồn kho để xuất / điều chỉnh âm
--   52009 Phiếu nhập đã nhận đủ hoặc đã hủy
--   52010 Dòng chi tiết phiếu nhập không tồn tại
-- =====================================================

-- 4.1. Quản lý nhà cung cấp
CREATE OR ALTER PROCEDURE dbo.usp_Supplier_Save
    @SupplierName   NVARCHAR(200),
    @Phone          NVARCHAR(15)  = NULL,
    @Email          NVARCHAR(100) = NULL,
    @Address        NVARCHAR(255) = NULL,
    @ContactPerson  NVARCHAR(100) = NULL,
    @IsActive       BIT           = 1,
    @SupplierID     INT           = NULL,          -- NULL = thêm mới
    @NewSupplierID  INT           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @SupplierName = LTRIM(RTRIM(@SupplierName));
    SET @Email = NULLIF(LTRIM(RTRIM(@Email)), N'');

    IF @SupplierName IS NULL OR @SupplierName = N''
        THROW 52002, N'Tên nhà cung cấp không được để trống.', 1;

    IF @Email IS NOT NULL AND @Email NOT LIKE N'_%@_%._%'
        THROW 52002, N'Email nhà cung cấp không hợp lệ.', 1;

    IF @SupplierID IS NULL
    BEGIN
        IF EXISTS (SELECT 1 FROM dbo.Suppliers WHERE SupplierName = @SupplierName)
            THROW 52002, N'Tên nhà cung cấp đã tồn tại.', 1;

        INSERT INTO dbo.Suppliers (SupplierName, Phone, Email, Address, ContactPerson, IsActive)
        VALUES (@SupplierName, @Phone, @Email, @Address, @ContactPerson, @IsActive);

        SET @NewSupplierID = SCOPE_IDENTITY();
        SELECT @NewSupplierID AS SupplierID;
    END
    ELSE
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM dbo.Suppliers WHERE SupplierID = @SupplierID)
            THROW 52001, N'Nhà cung cấp không tồn tại.', 1;

        IF EXISTS (SELECT 1 FROM dbo.Suppliers WHERE SupplierName = @SupplierName AND SupplierID <> @SupplierID)
            THROW 52002, N'Tên nhà cung cấp đã được sử dụng bởi nhà cung cấp khác.', 1;

        UPDATE dbo.Suppliers
        SET SupplierName  = @SupplierName,
            Phone         = @Phone,
            Email         = @Email,
            Address       = @Address,
            ContactPerson = @ContactPerson,
            IsActive      = @IsActive,
            UpdatedAt     = SYSDATETIME()
        WHERE SupplierID = @SupplierID;

        SET @NewSupplierID = @SupplierID;
        SELECT @NewSupplierID AS SupplierID;
    END
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Supplier_Search
    @Keyword    NVARCHAR(100) = NULL,
    @OnlyActive BIT           = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @Keyword = NULLIF(LTRIM(RTRIM(@Keyword)), N'');

    SELECT SupplierID, SupplierName, Phone, Email, Address, ContactPerson, IsActive, CreatedAt, UpdatedAt
    FROM dbo.Suppliers
    WHERE (@OnlyActive = 0 OR IsActive = 1)
      AND (@Keyword IS NULL
           OR SupplierName LIKE N'%' + @Keyword + N'%'
           OR Phone        LIKE N'%' + @Keyword + N'%'
           OR Email        LIKE N'%' + @Keyword + N'%'
           OR ContactPerson LIKE N'%' + @Keyword + N'%')
    ORDER BY SupplierName;
END;
GO

-- 4.2. Tạo / cập nhật phiếu nhập hàng (Draft)
CREATE OR ALTER PROCEDURE dbo.usp_PurchaseOrder_Create
    @SupplierID     INT,
    @WarehouseID    INT           = NULL,
    @ExpectedDate   DATETIME2(0)  = NULL,
    @Note           NVARCHAR(500) = NULL,
    @CreatedBy      INT           = NULL,
    @NewPOID        INT           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Suppliers WHERE SupplierID = @SupplierID AND IsActive = 1)
        THROW 52001, N'Nhà cung cấp không tồn tại hoặc đã ngừng hợp tác.', 1;

    IF @WarehouseID IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.Warehouses WHERE WarehouseID = @WarehouseID AND IsActive = 1)
        THROW 52007, N'Kho hàng không tồn tại hoặc đã ngừng hoạt động.', 1;

    INSERT INTO dbo.PurchaseOrders (SupplierID, WarehouseID, ExpectedDate, Note, CreatedBy, Status)
    VALUES (@SupplierID, @WarehouseID, @ExpectedDate, @Note, @CreatedBy, N'Draft');

    SET @NewPOID = SCOPE_IDENTITY();
    SELECT @NewPOID AS PurchaseOrderID;
END;
GO

-- Thêm / sửa dòng chi tiết phiếu nhập (chỉ khi Status = Draft)
CREATE OR ALTER PROCEDURE dbo.usp_PurchaseOrder_AddItem
    @PurchaseOrderID INT,
    @ProductID       INT,
    @Quantity        INT,
    @UnitCost        DECIMAL(18,2)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @PurchaseOrderID)
        THROW 52003, N'Phiếu nhập không tồn tại.', 1;

    IF (SELECT Status FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @PurchaseOrderID) <> N'Draft'
        THROW 52004, N'Chỉ được thêm sản phẩm khi phiếu còn ở trạng thái Draft.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.Products WHERE ProductID = @ProductID AND IsActive = 1)
        THROW 52005, N'Sản phẩm không tồn tại hoặc đã ngừng kinh doanh.', 1;

    IF @Quantity IS NULL OR @Quantity <= 0 OR @UnitCost IS NULL OR @UnitCost < 0
        THROW 52006, N'Số lượng phải > 0 và đơn giá không được âm.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        IF EXISTS (SELECT 1 FROM dbo.PurchaseOrderItems WHERE PurchaseOrderID = @PurchaseOrderID AND ProductID = @ProductID)
        BEGIN
            UPDATE dbo.PurchaseOrderItems
            SET Quantity = @Quantity,
                UnitCost = @UnitCost
            WHERE PurchaseOrderID = @PurchaseOrderID AND ProductID = @ProductID;
        END
        ELSE
        BEGIN
            INSERT INTO dbo.PurchaseOrderItems (PurchaseOrderID, ProductID, Quantity, UnitCost)
            VALUES (@PurchaseOrderID, @ProductID, @Quantity, @UnitCost);
        END

        -- Cập nhật tổng tiền phiếu
        UPDATE dbo.PurchaseOrders
        SET TotalAmount = (SELECT ISNULL(SUM(Quantity * UnitCost), 0)
                           FROM dbo.PurchaseOrderItems
                           WHERE PurchaseOrderID = @PurchaseOrderID),
            UpdatedAt = SYSDATETIME()
        WHERE PurchaseOrderID = @PurchaseOrderID;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- 4.3. Xác nhận nhận hàng (Received) – CẬP NHẬT TỒN KHO + GHI LỊCH SỬ
CREATE OR ALTER PROCEDURE dbo.usp_PurchaseOrder_Receive
    @PurchaseOrderID INT,
    @ReceivedBy      INT = NULL          -- UserID
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @PurchaseOrderID)
        THROW 52003, N'Phiếu nhập không tồn tại.', 1;

    DECLARE @Status NVARCHAR(20) = (SELECT Status FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @PurchaseOrderID);
    IF @Status NOT IN (N'Draft', N'Confirmed')
        THROW 52009, N'Phiếu nhập đã nhận hàng hoặc đã hủy, không thể nhận lại.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.PurchaseOrderItems WHERE PurchaseOrderID = @PurchaseOrderID)
        THROW 52006, N'Phiếu nhập chưa có sản phẩm nào.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- Khóa các dòng sản phẩm để tránh race condition
        DECLARE @Items TABLE (
            ProductID INT,
            Qty       INT,
            UnitCost  DECIMAL(18,2),
            WarehouseID INT
        );

        INSERT INTO @Items (ProductID, Qty, UnitCost, WarehouseID)
        SELECT poi.ProductID, poi.Quantity, poi.UnitCost, po.WarehouseID
        FROM dbo.PurchaseOrderItems poi
        JOIN dbo.PurchaseOrders po ON po.PurchaseOrderID = poi.PurchaseOrderID
        WHERE poi.PurchaseOrderID = @PurchaseOrderID;

        -- Cập nhật tồn kho Products + ghi StockTransactions + InventoryStocks
        DECLARE @ProductID INT, @Qty INT, @UnitCost DECIMAL(18,2), @WH INT;
        DECLARE @Before INT, @After INT;

        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT ProductID, Qty, UnitCost, WarehouseID FROM @Items;
        OPEN cur;
        FETCH NEXT FROM cur INTO @ProductID, @Qty, @UnitCost, @WH;

        WHILE @@FETCH_STATUS = 0
        BEGIN
            SELECT @Before = StockQuantity FROM dbo.Products WITH (UPDLOCK, ROWLOCK)
            WHERE ProductID = @ProductID;

            SET @After = @Before + @Qty;

            UPDATE dbo.Products
            SET StockQuantity = @After,
                PurchasePrice = CASE WHEN @UnitCost > 0 THEN @UnitCost ELSE PurchasePrice END,  -- cập nhật giá vốn gần nhất
                UpdatedAt = SYSDATETIME()
            WHERE ProductID = @ProductID;

            INSERT INTO dbo.StockTransactions
                (ProductID, WarehouseID, TransactionType, Quantity, QuantityBefore, QuantityAfter,
                 UnitCost, ReferenceType, ReferenceID, Notes, CreatedBy)
            VALUES
                (@ProductID, @WH, N'IN', @Qty, @Before, @After,
                 @UnitCost, N'PurchaseOrder', @PurchaseOrderID, N'Nhận hàng từ phiếu nhập', @ReceivedBy);

            -- Cập nhật / tạo dòng InventoryStocks (nếu có kho)
            IF @WH IS NOT NULL
            BEGIN
                IF EXISTS (SELECT 1 FROM dbo.InventoryStocks WHERE WarehouseID = @WH AND ProductID = @ProductID)
                    UPDATE dbo.InventoryStocks
                    SET Quantity = Quantity + @Qty, UpdatedAt = SYSDATETIME()
                    WHERE WarehouseID = @WH AND ProductID = @ProductID;
                ELSE
                    INSERT INTO dbo.InventoryStocks (WarehouseID, ProductID, Quantity)
                    VALUES (@WH, @ProductID, @Qty);
            END

            -- Đánh dấu đã nhận đủ
            UPDATE dbo.PurchaseOrderItems
            SET ReceivedQuantity = Quantity
            WHERE PurchaseOrderID = @PurchaseOrderID AND ProductID = @ProductID;

            FETCH NEXT FROM cur INTO @ProductID, @Qty, @UnitCost, @WH;
        END
        CLOSE cur;
        DEALLOCATE cur;

        -- Cập nhật trạng thái phiếu
        UPDATE dbo.PurchaseOrders
        SET Status = N'Received',
            ReceivedDate = SYSDATETIME(),
            UpdatedAt = SYSDATETIME()
        WHERE PurchaseOrderID = @PurchaseOrderID;

        COMMIT TRANSACTION;

        SELECT N'Nhận hàng thành công. Tồn kho đã được cập nhật.' AS Message;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- 4.4 + 4.5. Điều chỉnh tồn kho (ADJUST) – dùng chung cho tăng / giảm thủ công
CREATE OR ALTER PROCEDURE dbo.usp_Stock_Adjust
    @ProductID     INT,
    @QuantityChange INT,                 -- > 0 tăng, < 0 giảm
    @WarehouseID   INT           = NULL,
    @Notes         NVARCHAR(500) = NULL,
    @CreatedBy     INT           = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Products WHERE ProductID = @ProductID AND IsActive = 1)
        THROW 52005, N'Sản phẩm không tồn tại hoặc đã ngừng kinh doanh.', 1;

    IF @QuantityChange = 0
        THROW 52006, N'Số lượng điều chỉnh phải khác 0.', 1;

    IF @WarehouseID IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.Warehouses WHERE WarehouseID = @WarehouseID AND IsActive = 1)
        THROW 52007, N'Kho hàng không tồn tại.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @Before INT, @After INT, @AbsQty INT = ABS(@QuantityChange);
        DECLARE @Type NVARCHAR(20) = CASE WHEN @QuantityChange > 0 THEN N'IN' ELSE N'OUT' END;

        SELECT @Before = StockQuantity FROM dbo.Products WITH (UPDLOCK, ROWLOCK)
        WHERE ProductID = @ProductID;

        SET @After = @Before + @QuantityChange;

        IF @After < 0
            THROW 52008, N'Không đủ tồn kho để điều chỉnh (tồn sẽ bị âm).', 1;

        UPDATE dbo.Products
        SET StockQuantity = @After,
            UpdatedAt = SYSDATETIME()
        WHERE ProductID = @ProductID;

        INSERT INTO dbo.StockTransactions
            (ProductID, WarehouseID, TransactionType, Quantity, QuantityBefore, QuantityAfter,
             ReferenceType, Notes, CreatedBy)
        VALUES
            (@ProductID, @WarehouseID, @Type, @AbsQty, @Before, @After,
             N'Adjustment', ISNULL(@Notes, N'Điều chỉnh tồn kho thủ công'), @CreatedBy);

        -- Cập nhật InventoryStocks nếu có
        IF @WarehouseID IS NOT NULL
        BEGIN
            IF @QuantityChange < 0 AND NOT EXISTS (SELECT 1 FROM dbo.InventoryStocks WHERE WarehouseID=@WarehouseID AND ProductID=@ProductID AND Quantity>=ABS(@QuantityChange))
                THROW 52008,N'Không đủ tồn tại kho được chọn.',1;
            IF EXISTS (SELECT 1 FROM dbo.InventoryStocks WHERE WarehouseID = @WarehouseID AND ProductID = @ProductID)
                UPDATE dbo.InventoryStocks
                SET Quantity = Quantity + @QuantityChange, UpdatedAt = SYSDATETIME()
                WHERE WarehouseID = @WarehouseID AND ProductID = @ProductID;
            ELSE IF @QuantityChange > 0
                INSERT INTO dbo.InventoryStocks (WarehouseID, ProductID, Quantity)
                VALUES (@WarehouseID, @ProductID, @QuantityChange);
        END

        COMMIT TRANSACTION;

        SELECT @ProductID AS ProductID, @Before AS QuantityBefore, @After AS QuantityAfter,
               N'Điều chỉnh tồn kho thành công.' AS Message;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- 4.6. Kiểm tra hàng sắp hết (so sánh với MinStockLevel)
CREATE OR ALTER PROCEDURE dbo.usp_Stock_GetLowStock
    @OnlyOutOfStock BIT = 0          -- 1 = chỉ lấy hết hàng
AS
BEGIN
    SET NOCOUNT ON;

    SELECT p.ProductID, p.SKU, p.ProductName, c.CategoryName,
           p.StockQuantity, p.MinStockLevel,
           CASE WHEN p.StockQuantity = 0 THEN N'Hết hàng'
                WHEN p.StockQuantity <= p.MinStockLevel THEN N'Sắp hết'
                ELSE N'Còn hàng' END AS StockStatus,
           p.PurchasePrice, p.SellingPrice
    FROM dbo.Products p
    JOIN dbo.Categories c ON c.CategoryID = p.CategoryID
    WHERE p.IsActive = 1
      AND (
            (@OnlyOutOfStock = 1 AND p.StockQuantity = 0)
            OR
            (@OnlyOutOfStock = 0 AND p.StockQuantity <= p.MinStockLevel)
          )
    ORDER BY p.StockQuantity, p.ProductName;
END;
GO

-- Hủy phiếu nhập (chỉ Draft / Confirmed)
CREATE OR ALTER PROCEDURE dbo.usp_PurchaseOrder_Cancel
    @PurchaseOrderID INT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @PurchaseOrderID)
        THROW 52003, N'Phiếu nhập không tồn tại.', 1;

    DECLARE @Status NVARCHAR(20) = (SELECT Status FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @PurchaseOrderID);
    IF @Status = N'Received'
        THROW 52004, N'Không thể hủy phiếu đã nhận hàng.', 1;
    IF @Status = N'Cancelled'
        THROW 52004, N'Phiếu đã bị hủy trước đó.', 1;

    UPDATE dbo.PurchaseOrders
    SET Status = N'Cancelled', UpdatedAt = SYSDATETIME()
    WHERE PurchaseOrderID = @PurchaseOrderID;

    SELECT N'Đã hủy phiếu nhập.' AS Message;
END;
GO

-- =====================================================
-- NHIỆM VỤ 5: VIEW VÀ DỮ LIỆU MẪU
-- =====================================================

-- 5.1. View danh sách tồn kho
CREATE OR ALTER VIEW dbo.vw_InventoryList
AS
SELECT p.ProductID, p.SKU, p.ProductName, c.CategoryName,
       p.StockQuantity, p.MinStockLevel,
       p.PurchasePrice, p.SellingPrice,
       p.StockQuantity * p.PurchasePrice AS StockValue,
       CASE WHEN p.StockQuantity = 0 THEN N'Hết hàng'
            WHEN p.StockQuantity <= p.MinStockLevel THEN N'Sắp hết'
            ELSE N'Còn hàng' END AS StockStatus,
       p.IsActive, p.UpdatedAt
FROM dbo.Products p
JOIN dbo.Categories c ON c.CategoryID = p.CategoryID;
GO

-- 5.2. View lịch sử nhập xuất kho
CREATE OR ALTER VIEW dbo.vw_StockTransactionHistory
AS
SELECT t.TransactionID, t.CreatedAt, t.TransactionType,
       p.SKU, p.ProductName,
       t.Quantity, t.QuantityBefore, t.QuantityAfter,
       t.UnitCost, t.ReferenceType, t.ReferenceID,
       t.Notes, u.Username AS CreatedByUser,
       w.WarehouseName
FROM dbo.StockTransactions t
JOIN dbo.Products p ON p.ProductID = t.ProductID
LEFT JOIN dbo.Users u ON u.UserID = t.CreatedBy
LEFT JOIN dbo.Warehouses w ON w.WarehouseID = t.WarehouseID;
GO

-- 5.3. View sản phẩm sắp hết hàng
CREATE OR ALTER VIEW dbo.vw_LowStockProducts
AS
SELECT ProductID, SKU, ProductName, CategoryName,
       StockQuantity, MinStockLevel, StockStatus, StockValue
FROM dbo.vw_InventoryList
WHERE StockStatus IN (N'Sắp hết', N'Hết hàng') AND IsActive = 1;
GO

-- 5.4. Dữ liệu mẫu nhà cung cấp
INSERT INTO dbo.Suppliers (SupplierName, Phone, Email, Address, ContactPerson)
SELECT v.SupplierName, v.Phone, v.Email, v.Address, v.ContactPerson
FROM (VALUES
    (N'Công ty TNHH Phân phối ABC', '0909111222', 'contact@abc-dist.vn', N'12 Nguyễn Trãi, Hà Nội', N'Nguyễn Văn A'),
    (N'Nhà cung cấp Điện máy XYZ', '0909333444', 'sales@xyz-dm.vn', N'45 Lê Lợi, TP.HCM', N'Trần Thị B'),
    (N'Công ty CP Công nghệ Global', '0909555666', 'info@globaltech.vn', N'88 Trần Hưng Đạo, Đà Nẵng', N'Lê Hoàng C')
) AS v(SupplierName, Phone, Email, Address, ContactPerson)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Suppliers s WHERE s.SupplierName = v.SupplierName);
GO

-- 5.5. Dữ liệu mẫu kho hàng
INSERT INTO dbo.Warehouses (WarehouseName, Address, Phone)
SELECT v.WarehouseName, v.Address, v.Phone
FROM (VALUES
    (N'Kho chính Hà Nội', N'123 Nguyễn Trãi, Thanh Xuân, Hà Nội', '0241234567'),
    (N'Kho miền Nam', N'456 Nguyễn Văn Linh, Quận 7, TP.HCM', '0289876543')
) AS v(WarehouseName, Address, Phone)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Warehouses w WHERE w.WarehouseName = v.WarehouseName);
GO

-- =====================================================
-- NHIỆM VỤ 6: KIỂM TRA VÀ KIỂM THỬ (PASS/FAIL, dùng transaction + ROLLBACK)
-- =====================================================
SET NOCOUNT ON;
DECLARE @R TABLE (
    TestNo VARCHAR(10), Description NVARCHAR(200), Expected NVARCHAR(50), Actual NVARCHAR(50),
    Result AS (CASE WHEN Expected = Actual THEN 'PASS' ELSE 'FAIL' END)
);

DECLARE @SupplierID INT = (SELECT TOP 1 SupplierID FROM dbo.Suppliers ORDER BY SupplierID);
DECLARE @WarehouseID INT = (SELECT TOP 1 WarehouseID FROM dbo.Warehouses ORDER BY WarehouseID);
DECLARE @ProductID INT = (SELECT TOP 1 ProductID FROM dbo.Products WHERE IsActive = 1 ORDER BY ProductID);
DECLARE @POID INT, @BeforeStock INT, @AfterStock INT;

BEGIN TRY
    BEGIN TRANSACTION;

    -- 6.1. Tạo phiếu nhập + thêm sản phẩm
    EXEC dbo.usp_PurchaseOrder_Create
        @SupplierID = @SupplierID,
        @WarehouseID = @WarehouseID,
        @Note = N'Phiếu test TV3',
        @NewPOID = @POID OUTPUT;

    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.1.1', N'Tạo phiếu nhập Draft thành công', N'1',
            CAST((SELECT COUNT(*) FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @POID AND Status = N'Draft') AS NVARCHAR(10)));

    EXEC dbo.usp_PurchaseOrder_AddItem
        @PurchaseOrderID = @POID,
        @ProductID = @ProductID,
        @Quantity = 5,
        @UnitCost = 100000;

    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.1.2', N'Thêm sản phẩm vào phiếu nhập thành công', N'1',
            CAST((SELECT COUNT(*) FROM dbo.PurchaseOrderItems WHERE PurchaseOrderID = @POID) AS NVARCHAR(10)));

    -- 6.2. Nhận hàng → tồn kho tăng + có lịch sử
    SELECT @BeforeStock = StockQuantity FROM dbo.Products WHERE ProductID = @ProductID;

    EXEC dbo.usp_PurchaseOrder_Receive @PurchaseOrderID = @POID;

    SELECT @AfterStock = StockQuantity FROM dbo.Products WHERE ProductID = @ProductID;

    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.2.1', N'Nhận hàng → Status = Received', N'Received',
            (SELECT Status FROM dbo.PurchaseOrders WHERE PurchaseOrderID = @POID));

    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.2.2', N'Tồn kho tăng đúng 5 đơn vị', N'5',
            CAST(@AfterStock - @BeforeStock AS NVARCHAR(10)));

    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.2.3', N'Có bản ghi StockTransactions loại IN', N'1',
            CAST((SELECT COUNT(*) FROM dbo.StockTransactions
                  WHERE ReferenceType = N'PurchaseOrder' AND ReferenceID = @POID AND TransactionType = N'IN') AS NVARCHAR(10)));

    -- 6.3. Điều chỉnh tồn kho
    SELECT @BeforeStock = StockQuantity FROM dbo.Products WHERE ProductID = @ProductID;

    EXEC dbo.usp_Stock_Adjust
        @ProductID = @ProductID,
        @QuantityChange = -2,
        @WarehouseID = @WarehouseID,
        @Notes = N'Test điều chỉnh giảm';

    SELECT @AfterStock = StockQuantity FROM dbo.Products WHERE ProductID = @ProductID;

    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.3.1', N'Điều chỉnh giảm 2 → tồn giảm đúng', N'2',
            CAST(@BeforeStock - @AfterStock AS NVARCHAR(10)));

    -- 6.5. Kiểm tra hàng sắp hết (view + SP)
    INSERT @R (TestNo, Description, Expected, Actual)
    VALUES ('6.5.1', N'View vw_LowStockProducts hoạt động', N'OK',
            CASE WHEN (SELECT COUNT(*) FROM dbo.vw_LowStockProducts) = (SELECT COUNT(*) FROM dbo.Products WHERE IsActive=1 AND StockQuantity<=MinStockLevel) THEN N'OK' ELSE N'FAIL' END);

    ROLLBACK TRANSACTION;   -- Không để lại dữ liệu test
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

    -- 6.4. Không cho tồn kho âm
    BEGIN TRY
        EXEC dbo.usp_Stock_Adjust @ProductID = @ProductID, @QuantityChange = -999999;
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.4.1', N'Điều chỉnh làm tồn âm phải bị chặn', N'52008', N'NO ERROR');
    END TRY
    BEGIN CATCH
        INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.4.1', N'Điều chỉnh làm tồn âm phải bị chặn', N'52008', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
    END CATCH;


SELECT * FROM @R ORDER BY TestNo;
GO


-- =====================================================
-- THÀNH VIÊN 4 (PHẦN A): KHÁCH HÀNG, NHẬT KÝ, CẤU HÌNH
-- Dùng chung database QuanLyBanHang. Mã lỗi TV4: 53001-53099.
-- Phần B (báo cáo, cần bảng đơn hàng của TV5) nằm phía dưới, SAU phần của TV5.
-- =====================================================

-- =====================================================
-- NHIỆM VỤ 1 + 2: TẠO BẢNG VÀ RÀNG BUỘC
-- =====================================================

-- 1.1. Bảng Customers.
-- AccountUserID (tùy chọn): liên kết khách hàng với tài khoản đăng nhập vai trò Customer; mỗi tài khoản gắn tối đa 1 khách.
IF OBJECT_ID(N'dbo.Customers', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Customers
    (
        CustomerID     INT IDENTITY(1,1) NOT NULL,
        FullName       NVARCHAR(100)  NOT NULL,
        Phone          VARCHAR(15)    NOT NULL,
        Email          VARCHAR(100)   NULL,
        Address        NVARCHAR(255)  NULL,
        Gender         NVARCHAR(10)   NULL,
        DateOfBirth    DATE           NULL,
        CustomerType   NVARCHAR(20)   NOT NULL CONSTRAINT DF_Customers_Type    DEFAULT N'Thường',
        LoyaltyPoints  INT            NOT NULL CONSTRAINT DF_Customers_Points  DEFAULT 0,
        IsActive       BIT            NOT NULL CONSTRAINT DF_Customers_Active  DEFAULT 1,
        AccountUserID  INT            NULL,
        CreatedAt      DATETIME2(0)   NOT NULL CONSTRAINT DF_Customers_Created DEFAULT SYSDATETIME(),
        UpdatedAt      DATETIME2(0)   NULL,

        -- 2.1. Khóa chính
        CONSTRAINT PK_Customers PRIMARY KEY (CustomerID),

        -- 2.2. Khóa ngoại
        CONSTRAINT FK_Customers_Users FOREIGN KEY (AccountUserID) REFERENCES dbo.Users(UserID),

        -- 2.3. Duy nhất
        CONSTRAINT UQ_Customers_Phone UNIQUE (Phone),

        -- 2.4. Kiểm tra dữ liệu hợp lệ
        CONSTRAINT CK_Customers_FullName CHECK (LEN(LTRIM(RTRIM(FullName))) > 0),
        CONSTRAINT CK_Customers_Phone    CHECK (Phone NOT LIKE '%[^0-9]%' AND LEN(Phone) BETWEEN 9 AND 11),
        CONSTRAINT CK_Customers_Email    CHECK (Email IS NULL OR Email LIKE '%_@__%.__%'),
        CONSTRAINT CK_Customers_Gender   CHECK (Gender IS NULL OR Gender IN (N'Nam', N'Nữ', N'Khác')),
        CONSTRAINT CK_Customers_Type     CHECK (CustomerType IN (N'Thường', N'Thân thiết', N'VIP')),
        CONSTRAINT CK_Customers_Points   CHECK (LoyaltyPoints >= 0),
        CONSTRAINT CK_Customers_DOB      CHECK (DateOfBirth IS NULL OR DateOfBirth >= '1900-01-01')
    );
END
GO

-- Email duy nhất (cho phép nhiều khách không có email); mỗi tài khoản gắn tối đa 1 khách hàng.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_Customers_Email' AND object_id = OBJECT_ID(N'dbo.Customers'))
    CREATE UNIQUE INDEX UX_Customers_Email ON dbo.Customers(Email) WHERE Email IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_Customers_AccountUserID' AND object_id = OBJECT_ID(N'dbo.Customers'))
    CREATE UNIQUE INDEX UX_Customers_AccountUserID ON dbo.Customers(AccountUserID) WHERE AccountUserID IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Customers_FullName' AND object_id = OBJECT_ID(N'dbo.Customers'))
    CREATE INDEX IX_Customers_FullName ON dbo.Customers(FullName);
GO

-- 1.2. Bảng AuditLogs (UserID tham chiếu Users: người thực hiện; NULL = hệ thống).
-- Lưu ý: tài khoản đã có nhật ký sẽ không xóa được (usp_User_Delete báo 50010) -> dùng khóa tài khoản.
IF OBJECT_ID(N'dbo.AuditLogs', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.AuditLogs
    (
        LogID       BIGINT IDENTITY(1,1) NOT NULL,
        UserID      INT            NULL,
        Action      NVARCHAR(50)   NOT NULL,       -- INSERT / UPDATE / DELETE / LOGIN / SYSTEM ...
        TableName   NVARCHAR(100)  NULL,
        RecordID    NVARCHAR(50)   NULL,
        OldValue    NVARCHAR(MAX)  NULL,
        NewValue    NVARCHAR(MAX)  NULL,
        Description NVARCHAR(500)  NULL,
        IPAddress   VARCHAR(45)    NULL,
        CreatedAt   DATETIME2(0)   NOT NULL CONSTRAINT DF_AuditLogs_Created DEFAULT SYSDATETIME(),
        CONSTRAINT PK_AuditLogs PRIMARY KEY (LogID),
        CONSTRAINT FK_AuditLogs_Users FOREIGN KEY (UserID) REFERENCES dbo.Users(UserID),
        CONSTRAINT CK_AuditLogs_Action CHECK (LEN(LTRIM(RTRIM(Action))) > 0)
    );
END
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_AuditLogs_CreatedAt' AND object_id = OBJECT_ID(N'dbo.AuditLogs'))
    CREATE INDEX IX_AuditLogs_CreatedAt ON dbo.AuditLogs(CreatedAt DESC);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_AuditLogs_Table' AND object_id = OBJECT_ID(N'dbo.AuditLogs'))
    CREATE INDEX IX_AuditLogs_Table ON dbo.AuditLogs(TableName, RecordID);
GO

-- 1.3. Bảng AppSettings.
IF OBJECT_ID(N'dbo.AppSettings', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.AppSettings
    (
        SettingKey   NVARCHAR(100) NOT NULL,
        SettingValue NVARCHAR(500) NULL,
        Description  NVARCHAR(255) NULL,
        UpdatedAt    DATETIME2(0)  NOT NULL CONSTRAINT DF_AppSettings_Updated DEFAULT SYSDATETIME(),
        CONSTRAINT PK_AppSettings PRIMARY KEY (SettingKey),
        CONSTRAINT CK_AppSettings_Key CHECK (LEN(LTRIM(RTRIM(SettingKey))) > 0)
    );
END
GO

-- =====================================================
-- NHIỆM VỤ 3 (phần A): STORED PROCEDURE KHÁCH HÀNG
-- Mã lỗi TV4: 53001 họ tên trống | 53002 SĐT sai định dạng | 53003 email sai định dạng
--             53004 SĐT đã tồn tại | 53005 email đã tồn tại | 53006 tài khoản liên kết không tồn tại
--             53007 tài khoản đã gắn với khách hàng khác | 53010 không tìm thấy khách hàng
-- @ActorUserID = người thực hiện thao tác (ghi vào AuditLogs).
-- =====================================================

-- 3.1. Thêm khách hàng
CREATE OR ALTER PROCEDURE dbo.usp_AddCustomer
    @FullName       NVARCHAR(100),
    @Phone          VARCHAR(15),
    @Email          VARCHAR(100)  = NULL,
    @Address        NVARCHAR(255) = NULL,
    @Gender         NVARCHAR(10)  = NULL,
    @DateOfBirth    DATE          = NULL,
    @AccountUserID  INT           = NULL,
    @ActorUserID    INT           = NULL,
    @NewCustomerID  INT           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @FullName = LTRIM(RTRIM(@FullName));
    SET @Phone    = LTRIM(RTRIM(@Phone));
    SET @Email    = NULLIF(LTRIM(RTRIM(@Email)), '');

    IF @FullName IS NULL OR @FullName = N''
        THROW 53001, N'Họ tên khách hàng không được để trống.', 1;
    IF @Phone IS NULL OR @Phone LIKE '%[^0-9]%' OR LEN(@Phone) NOT BETWEEN 9 AND 11
        THROW 53002, N'Số điện thoại không hợp lệ (chỉ gồm 9-11 chữ số).', 1;
    IF @Email IS NOT NULL AND @Email NOT LIKE '%_@__%.__%'
        THROW 53003, N'Email không hợp lệ.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Customers WHERE Phone = @Phone)
        THROW 53004, N'Số điện thoại đã tồn tại.', 1;
    IF @Email IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.Customers WHERE Email = @Email)
        THROW 53005, N'Email đã tồn tại.', 1;
    IF @AccountUserID IS NOT NULL AND NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @AccountUserID)
        THROW 53006, N'Tài khoản liên kết không tồn tại.', 1;
    IF @AccountUserID IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.Customers WHERE AccountUserID = @AccountUserID)
        THROW 53007, N'Tài khoản này đã được gắn với một khách hàng khác.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
INSERT INTO dbo.Customers
    (CustomerCode, FullName, Phone, Email, Address,
     Gender, DateOfBirth, AccountUserID)
VALUES
(
    N'KH' + RIGHT(
        REPLACE(CONVERT(NVARCHAR(36), NEWID()), N'-', N''),
        8
    ),
    @FullName,
    @Phone,
    @Email,
    @Address,
    @Gender,
    @DateOfBirth,
    @AccountUserID
);
        SET @NewCustomerID = SCOPE_IDENTITY();

     INSERT INTO dbo.AuditLogs
    (UserID, UserName, ActionType, Description, TableName, RecordID)
VALUES
(
    @AccountUserID,
    N'SYSTEM',
    N'INSERT',
    CONCAT(
        N'Thêm khách hàng mới: ',
        @FullName,
        N'; Phone: ', @Phone,
        N'; Email: ', ISNULL(@Email, N'')
    ),
    N'Customers',
    @NewCustomerID
);
        

        COMMIT TRANSACTION;

        SELECT @NewCustomerID AS CustomerID, N'Thêm khách hàng thành công' AS Message;
    END TRY
    BEGIN CATCH
        DECLARE @Num INT = ERROR_NUMBER(), @Msg NVARCHAR(2048) = ERROR_MESSAGE();
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        -- Hai người cùng thêm một lúc: ràng buộc UNIQUE chặn, đổi sang mã lỗi nghiệp vụ.
        IF @Num IN (2601, 2627) AND @Msg LIKE N'%Phone%' THROW 53004, N'Số điện thoại đã tồn tại.', 1;
        IF @Num IN (2601, 2627) AND @Msg LIKE N'%Email%' THROW 53005, N'Email đã tồn tại.', 1;
        THROW;
    END CATCH
END
GO

-- 3.2. Cập nhật khách hàng
-- Thông tin cá nhân (họ tên, SĐT, email, địa chỉ, giới tính, ngày sinh) được GHI ĐÈ TOÀN BỘ:
-- giá trị NULL truyền vào sẽ xóa dữ liệu cũ, nên C# phải gửi đủ giá trị hiện tại của các trường muốn giữ.
-- Riêng @CustomerType và @IsActive: NULL = giữ nguyên.
CREATE OR ALTER PROCEDURE dbo.usp_UpdateCustomer
    @CustomerID   INT,
    @FullName     NVARCHAR(100),
    @Phone        VARCHAR(15),
    @Email        VARCHAR(100)  = NULL,
    @Address      NVARCHAR(255) = NULL,
    @Gender       NVARCHAR(10)  = NULL,
    @DateOfBirth  DATE          = NULL,
    @CustomerType NVARCHAR(20)  = NULL,
    @IsActive     BIT           = NULL,
    @ActorUserID  INT           = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @FullName = LTRIM(RTRIM(@FullName));
    SET @Phone    = LTRIM(RTRIM(@Phone));
    SET @Email    = NULLIF(LTRIM(RTRIM(@Email)), '');

    IF NOT EXISTS (SELECT 1 FROM dbo.Customers WHERE CustomerID = @CustomerID)
        THROW 53010, N'Không tìm thấy khách hàng.', 1;
    IF @FullName IS NULL OR @FullName = N''
        THROW 53001, N'Họ tên khách hàng không được để trống.', 1;
    IF @Phone IS NULL OR @Phone LIKE '%[^0-9]%' OR LEN(@Phone) NOT BETWEEN 9 AND 11
        THROW 53002, N'Số điện thoại không hợp lệ (chỉ gồm 9-11 chữ số).', 1;
    IF @Email IS NOT NULL AND @Email NOT LIKE '%_@__%.__%'
        THROW 53003, N'Email không hợp lệ.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Customers WHERE Phone = @Phone AND CustomerID <> @CustomerID)
        THROW 53004, N'Số điện thoại đã được khách hàng khác sử dụng.', 1;
    IF @Email IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.Customers WHERE Email = @Email AND CustomerID <> @CustomerID)
        THROW 53005, N'Email đã được khách hàng khác sử dụng.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @Old NVARCHAR(MAX);
        SELECT @Old = CONCAT(N'FullName=', FullName, N'; Phone=', Phone, N'; Email=', ISNULL(Email, N''),
                             N'; Type=', CustomerType, N'; Active=', IsActive)
        FROM dbo.Customers WHERE CustomerID = @CustomerID;

        UPDATE dbo.Customers
        SET FullName     = @FullName,
            Phone        = @Phone,
            Email        = @Email,
            Address      = @Address,
            Gender       = @Gender,
            DateOfBirth  = @DateOfBirth,
            CustomerType = ISNULL(@CustomerType, CustomerType),
            IsActive     = ISNULL(@IsActive, IsActive),
            UpdatedAt    = SYSDATETIME()
        WHERE CustomerID = @CustomerID;

    INSERT INTO dbo.AuditLogs
    (UserID, UserName, ActionType, Description, TableName, RecordID)
SELECT
    @ActorUserID,
    N'SYSTEM',
    N'UPDATE',
    CONCAT(
        N'Cập nhật khách hàng: ',
        FullName,
        N'; Phone: ', Phone,
        N'; Email: ', ISNULL(Email, N''),
        N'; Type: ', CustomerType,
        N'; Active: ', IsActive
    ),
    N'Customers',
    @CustomerID
FROM dbo.Customers
WHERE CustomerID = @CustomerID;
        COMMIT TRANSACTION;

        SELECT N'Cập nhật khách hàng thành công' AS Message;
    END TRY
    BEGIN CATCH
        DECLARE @Num INT = ERROR_NUMBER(), @Msg NVARCHAR(2048) = ERROR_MESSAGE();
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        IF @Num IN (2601, 2627) AND @Msg LIKE N'%Phone%' THROW 53004, N'Số điện thoại đã được khách hàng khác sử dụng.', 1;
        IF @Num IN (2601, 2627) AND @Msg LIKE N'%Email%' THROW 53005, N'Email đã được khách hàng khác sử dụng.', 1;
        THROW;
    END CATCH
END
GO

-- 3.3. Tìm kiếm khách hàng (theo tên / SĐT / email, có phân trang; TotalRows dùng để tính số trang)
CREATE OR ALTER PROCEDURE dbo.usp_SearchCustomers
    @Keyword      NVARCHAR(100) = NULL,
    @CustomerType NVARCHAR(20)  = NULL,
    @OnlyActive   BIT           = 1,
    @PageNumber   INT           = 1,
    @PageSize     INT           = 20
AS
BEGIN
    SET NOCOUNT ON;
    SET @Keyword = NULLIF(LTRIM(RTRIM(@Keyword)), N'');
    IF @PageNumber IS NULL OR @PageNumber < 1 SET @PageNumber = 1;
    IF @PageSize   IS NULL OR @PageSize   < 1 SET @PageSize   = 20;

    SELECT c.CustomerID, c.FullName, c.Phone, c.Email, c.Address, c.Gender, c.DateOfBirth,
           c.CustomerType, c.LoyaltyPoints, c.IsActive, c.CreatedAt,
           COUNT(*) OVER() AS TotalRows
    FROM dbo.Customers c
    WHERE (@Keyword IS NULL
           OR c.FullName LIKE N'%' + @Keyword + N'%'
           OR c.Phone    LIKE '%' + @Keyword + '%'
           OR c.Email    LIKE '%' + @Keyword + '%')
      AND (@CustomerType IS NULL OR c.CustomerType = @CustomerType)
      AND (@OnlyActive = 0 OR c.IsActive = 1)
    ORDER BY c.FullName, c.CustomerID
    OFFSET (@PageNumber - 1) * @PageSize ROWS FETCH NEXT @PageSize ROWS ONLY;
END
GO


-- =====================================================
-- THÀNH VIÊN 5: QUẢN LÝ ĐƠN HÀNG VÀ THANH TOÁN
-- Phần bảng đơn hàng (SalesOrders, SalesOrderItems) được viết sẵn vì báo cáo của TV4 phụ thuộc vào chúng.
-- Mã lỗi TV5: 54001-54099.
-- Quy tắc cho TV5: khi bán hàng phải trừ Products.StockQuantity và ghi lịch sử kho trong CÙNG transaction;
-- khi hủy/đổi trả phải cộng lại; Status của SalesOrders chỉ gồm Pending / Completed / Cancelled
-- (muốn thêm trạng thái thì sửa CK_SalesOrders_Status và báo TV4 vì báo cáo chỉ tính đơn Completed).
-- =====================================================

-- NHIỆM VỤ 1: TẠO CÁC BẢNG ĐƠN HÀNG.

-- 1.1. Tạo bảng SalesOrders (Lưu thông tin đơn hàng bán).
-- CustomerID = NULL: khách vãng lai. CreatedBy = nhân viên/tài khoản lập đơn.
IF OBJECT_ID(N'dbo.SalesOrders', N'U') IS NULL
CREATE TABLE dbo.SalesOrders (
    OrderID     INT IDENTITY(1,1) NOT NULL,
    OrderCode AS ('SO'+CONVERT(VARCHAR(10),OrderID)) PERSISTED,
    PaymentStatus NVARCHAR(20) NOT NULL DEFAULT N'Unpaid' CHECK (PaymentStatus IN (N'Unpaid',N'Partial',N'Paid',N'Refunded')),
    CustomerID  INT               NULL,
    CreatedBy   INT               NULL,
    OrderDate   DATETIME2(0)      NOT NULL,
    TotalAmount DECIMAL(18,2)     NOT NULL,
    Status      NVARCHAR(20)      NOT NULL,
    Note        NVARCHAR(500)     NULL,
    UpdatedAt   DATETIME2(0)      NULL
);
GO

-- 1.2. Tạo bảng SalesOrderItems (Lưu chi tiết sản phẩm trong đơn hàng).
IF OBJECT_ID(N'dbo.SalesOrderItems', N'U') IS NULL
CREATE TABLE dbo.SalesOrderItems (
    OrderItemID INT IDENTITY(1,1) NOT NULL,
    OrderID     INT               NOT NULL,
    ProductID   INT               NOT NULL,
    Quantity    INT               NOT NULL,
    UnitPrice   DECIMAL(18,2)     NOT NULL,
    DiscountAmount DECIMAL(18,2) NOT NULL DEFAULT 0,
CONSTRAINT CK_SalesOrderItems_DiscountAmount
CHECK (DiscountAmount >= 0 AND DiscountAmount <= Quantity * UnitPrice),
    LineTotal AS (CONVERT(DECIMAL(18,2), Quantity * UnitPrice - DiscountAmount)) PERSISTED
);
GO


IF COL_LENGTH('dbo.SalesOrders','OrderCode') IS NULL
 ALTER TABLE dbo.SalesOrders ADD OrderCode AS ('SO'+CONVERT(VARCHAR(10),OrderID)) PERSISTED;
IF COL_LENGTH('dbo.SalesOrders','PaymentStatus') IS NULL
 ALTER TABLE dbo.SalesOrders ADD PaymentStatus NVARCHAR(20) NOT NULL DEFAULT N'Unpaid' CHECK (PaymentStatus IN (N'Unpaid',N'Partial',N'Paid',N'Refunded'));
IF COL_LENGTH('dbo.SalesOrderItems','DiscountAmount') IS NULL
 ALTER TABLE dbo.SalesOrderItems ADD DiscountAmount DECIMAL(18,2) NOT NULL DEFAULT 0 CHECK (DiscountAmount >= 0 AND DiscountAmount <= Quantity * UnitPrice);
GO
IF COL_LENGTH('dbo.SalesOrderItems','LineTotal') IS NULL
 ALTER TABLE dbo.SalesOrderItems ADD LineTotal AS (CONVERT(DECIMAL(18,2),Quantity*UnitPrice-DiscountAmount)) PERSISTED;
GO

-- NHIỆM VỤ 2: TẠO CÁC BẢNG THANH TOÁN VÀ HÓA ĐƠN.

-- 2.1. Tạo bảng Payments (Lưu thông tin thanh toán).
IF OBJECT_ID('dbo.Payments','U') IS NULL
CREATE TABLE dbo.Payments (
 PaymentID INT IDENTITY PRIMARY KEY,
 OrderID INT NOT NULL REFERENCES dbo.SalesOrders(OrderID),
 PaymentDate DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
 Amount DECIMAL(18,2) NOT NULL CHECK(Amount>0),
 PaymentMethod VARCHAR(20) NOT NULL CHECK(PaymentMethod IN ('Cash','BankTransfer','Card','EWallet')),
 PaymentStatus VARCHAR(20) NOT NULL DEFAULT 'Success' CHECK(PaymentStatus IN ('Success','Failed')),
 TransactionCode VARCHAR(60) NULL,
 Notes NVARCHAR(300) NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.Payments') AND name=N'UX_Payments_TransactionCode')
 CREATE UNIQUE INDEX UX_Payments_TransactionCode ON dbo.Payments(TransactionCode) WHERE TransactionCode IS NOT NULL;
GO

-- 2.2. Tạo bảng Invoices (Lưu thông tin hóa đơn).
IF OBJECT_ID('dbo.Invoices','U') IS NULL
CREATE TABLE dbo.Invoices (
 InvoiceID INT IDENTITY PRIMARY KEY,
 OrderID INT NOT NULL UNIQUE REFERENCES dbo.SalesOrders(OrderID),
 InvoiceNumber AS ('INV'+CONVERT(VARCHAR(10),InvoiceID)) PERSISTED,
 InvoiceDate DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
 TotalAmount DECIMAL(18,2) NOT NULL CHECK(TotalAmount>=0),
 InvoiceStatus VARCHAR(20) NOT NULL DEFAULT 'Issued' CHECK(InvoiceStatus IN ('Issued','Cancelled'))
);
GO


-- NHIỆM VỤ 3: TẠO CÁC BẢNG ĐỔI TRẢ VÀ HOÀN TIỀN.

-- 3.1. Tạo bảng Returns (Lưu thông tin phiếu đổi trả).
IF OBJECT_ID('dbo.Returns','U') IS NULL
CREATE TABLE dbo.Returns (
 ReturnID INT IDENTITY PRIMARY KEY,
 OrderID INT NOT NULL REFERENCES dbo.SalesOrders(OrderID),
 ReturnDate DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
 Reason NVARCHAR(500) NOT NULL,
 ReturnStatus VARCHAR(20) NOT NULL DEFAULT 'Pending' CHECK(ReturnStatus IN ('Pending','Approved','Rejected','Refunded')),
 RefundAmount DECIMAL(18,2) NOT NULL DEFAULT 0 CHECK(RefundAmount>=0),
 RefundMethod VARCHAR(20) NULL CHECK(RefundMethod IN ('Cash','BankTransfer','Card','EWallet'))
);
GO

-- 3.2. Tạo bảng ReturnItems (Lưu chi tiết sản phẩm đổi trả).
IF OBJECT_ID('dbo.ReturnItems','U') IS NULL
CREATE TABLE dbo.ReturnItems (
 ReturnItemID INT IDENTITY PRIMARY KEY,
 ReturnID INT NOT NULL REFERENCES dbo.Returns(ReturnID),
 OrderItemID INT NOT NULL REFERENCES dbo.SalesOrderItems(OrderItemID),
 Quantity INT NOT NULL CHECK(Quantity>0),
 RefundAmount DECIMAL(18,2) NOT NULL CHECK(RefundAmount>=0),
 CONSTRAINT UQ_Return_OrderItem UNIQUE(ReturnID,OrderItemID)
);
GO


-- NHIỆM VỤ 4: THIẾT LẬP CÁC RÀNG BUỘC DỮ LIỆU.

-- 4.1. Thiết lập khóa chính (PRIMARY KEY).
IF OBJECT_ID(N'dbo.PK_SalesOrders', N'PK') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT PK_SalesOrders PRIMARY KEY (OrderID);
IF OBJECT_ID(N'dbo.PK_SalesOrderItems', N'PK') IS NULL
    ALTER TABLE dbo.SalesOrderItems ADD CONSTRAINT PK_SalesOrderItems PRIMARY KEY (OrderItemID);
GO

-- 4.2. Thiết lập khóa ngoại (FOREIGN KEY). Xóa đơn -> tự xóa chi tiết đơn.
IF OBJECT_ID(N'dbo.FK_SalesOrders_Customers', N'F') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT FK_SalesOrders_Customers
        FOREIGN KEY (CustomerID) REFERENCES dbo.Customers(CustomerID);
IF OBJECT_ID(N'dbo.FK_SalesOrders_Users', N'F') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT FK_SalesOrders_Users
        FOREIGN KEY (CreatedBy) REFERENCES dbo.Users(UserID);
IF OBJECT_ID(N'dbo.FK_SalesOrderItems_SalesOrders', N'F') IS NULL
    ALTER TABLE dbo.SalesOrderItems ADD CONSTRAINT FK_SalesOrderItems_SalesOrders
        FOREIGN KEY (OrderID) REFERENCES dbo.SalesOrders(OrderID) ON DELETE CASCADE;
IF OBJECT_ID(N'dbo.FK_SalesOrderItems_Products', N'F') IS NULL
    ALTER TABLE dbo.SalesOrderItems ADD CONSTRAINT FK_SalesOrderItems_Products
        FOREIGN KEY (ProductID) REFERENCES dbo.Products(ProductID);
-- Mỗi sản phẩm chỉ xuất hiện một lần trong một đơn (muốn tăng số lượng thì sửa Quantity).
IF OBJECT_ID(N'dbo.UQ_SalesOrderItems_Order_Product', N'UQ') IS NULL
    ALTER TABLE dbo.SalesOrderItems ADD CONSTRAINT UQ_SalesOrderItems_Order_Product UNIQUE (OrderID, ProductID);
GO

-- 4.3. Kiểm tra số lượng sản phẩm trong đơn hàng.
IF OBJECT_ID(N'dbo.CK_SalesOrderItems_Quantity', N'C') IS NULL
    ALTER TABLE dbo.SalesOrderItems ADD CONSTRAINT CK_SalesOrderItems_Quantity CHECK (Quantity > 0);
IF OBJECT_ID(N'dbo.CK_SalesOrderItems_UnitPrice', N'C') IS NULL
    ALTER TABLE dbo.SalesOrderItems ADD CONSTRAINT CK_SalesOrderItems_UnitPrice CHECK (UnitPrice >= 0);
GO

-- 4.4. Kiểm tra tổng tiền đơn hàng hợp lệ.
IF OBJECT_ID(N'dbo.CK_SalesOrders_TotalAmount', N'C') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT CK_SalesOrders_TotalAmount CHECK (TotalAmount >= 0);
GO

-- 4.5. Thiết lập trạng thái đơn hàng (và thanh toán: TV5 bổ sung ở bảng Payments).
IF OBJECT_ID(N'dbo.DF_SalesOrders_OrderDate', N'D') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT DF_SalesOrders_OrderDate DEFAULT SYSDATETIME() FOR OrderDate;
IF OBJECT_ID(N'dbo.DF_SalesOrders_TotalAmount', N'D') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT DF_SalesOrders_TotalAmount DEFAULT 0 FOR TotalAmount;
IF OBJECT_ID(N'dbo.DF_SalesOrders_Status', N'D') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT DF_SalesOrders_Status DEFAULT N'Pending' FOR Status;
IF OBJECT_ID(N'dbo.CK_SalesOrders_Status', N'C') IS NULL
    ALTER TABLE dbo.SalesOrders ADD CONSTRAINT CK_SalesOrders_Status
        CHECK (Status IN (N'Pending', N'Completed', N'Cancelled'));
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_SalesOrders_Customer' AND object_id = OBJECT_ID(N'dbo.SalesOrders'))
    CREATE INDEX IX_SalesOrders_Customer ON dbo.SalesOrders(CustomerID, OrderDate);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_SalesOrders_OrderDate' AND object_id = OBJECT_ID(N'dbo.SalesOrders'))
    CREATE INDEX IX_SalesOrders_OrderDate ON dbo.SalesOrders(OrderDate, Status);
GO


-- NHIỆM VỤ 5: TẠO CÁC STORED PROCEDURE.

-- 5.1. Tạo Stored Procedure tạo đơn hàng.
CREATE OR ALTER PROCEDURE dbo.usp_CreateSalesOrder
 @CustomerID INT=NULL, @UserID INT=NULL, @Notes NVARCHAR(500)=NULL, @OrderID INT OUTPUT
AS
BEGIN
 SET NOCOUNT ON;
 INSERT dbo.SalesOrders(CustomerID,CreatedBy,Note) VALUES(@CustomerID,@UserID,@Notes);
 SET @OrderID=CONVERT(INT,SCOPE_IDENTITY());
END;
GO

-- 5.2. Tạo Stored Procedure thêm sản phẩm vào đơn hàng.
CREATE OR ALTER PROCEDURE dbo.usp_AddSalesOrderItem
 @OrderID INT,@ProductID INT,@ProductName NVARCHAR(200),@Quantity INT,@UnitPrice DECIMAL(18,2),@DiscountAmount DECIMAL(18,2)=0
AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 IF @Quantity IS NULL OR @UnitPrice IS NULL OR @DiscountAmount IS NULL OR @Quantity<=0 OR @UnitPrice<0 OR @DiscountAmount<0 OR @DiscountAmount>@Quantity*@UnitPrice THROW 54001,N'So luong/gia/chiet khau khong hop le',1;
 BEGIN TRY
 BEGIN TRAN;
 IF NOT EXISTS(SELECT 1 FROM dbo.SalesOrders WITH(UPDLOCK,HOLDLOCK) WHERE OrderID=@OrderID AND Status='Pending' AND PaymentStatus='Unpaid')
 BEGIN THROW 54002,N'Don hang khong ton tai hoac khong the sua',1; END;
 IF NOT EXISTS (SELECT 1 FROM dbo.Products WITH(UPDLOCK,HOLDLOCK) WHERE ProductID=@ProductID AND IsActive=1 AND StockQuantity>=@Quantity AND SellingPrice=@UnitPrice)
 THROW 54015,N'Sản phẩm không hợp lệ, sai giá hoặc không đủ tồn kho',1;
 IF EXISTS(SELECT 1 FROM dbo.SalesOrderItems WHERE OrderID=@OrderID AND ProductID=@ProductID)
 BEGIN THROW 54003,N'San pham da co trong don, hay chon san pham khac',1; END;
 INSERT dbo.SalesOrderItems(OrderID,ProductID,Quantity,UnitPrice,DiscountAmount)
 VALUES(@OrderID,@ProductID,@Quantity,@UnitPrice,@DiscountAmount);
 UPDATE dbo.SalesOrders SET TotalAmount=(SELECT COALESCE(SUM(LineTotal),0) FROM dbo.SalesOrderItems WHERE OrderID=@OrderID) WHERE OrderID=@OrderID;
 COMMIT;
 END TRY
 BEGIN CATCH
 IF @@TRANCOUNT > 0 ROLLBACK;
 THROW;
 END CATCH;
END;
GO

-- 5.3. Tạo Stored Procedure tính tổng tiền đơn hàng.
CREATE OR ALTER PROCEDURE dbo.usp_CalculateOrderTotal @OrderID INT
AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 BEGIN TRY
 BEGIN TRAN;
 IF NOT EXISTS(SELECT 1 FROM dbo.SalesOrders WITH(UPDLOCK,HOLDLOCK) WHERE OrderID=@OrderID AND Status=N'Pending' AND PaymentStatus=N'Unpaid')
 BEGIN THROW 54004,N'Khong tim thay don hang',1; END;
 UPDATE dbo.SalesOrders SET TotalAmount=(SELECT COALESCE(SUM(LineTotal),0) FROM dbo.SalesOrderItems WHERE OrderID=@OrderID) WHERE OrderID=@OrderID;
 COMMIT;
 END TRY
 BEGIN CATCH
 IF @@TRANCOUNT > 0 ROLLBACK;
 THROW;
 END CATCH;
 SELECT OrderID,TotalAmount FROM dbo.SalesOrders WHERE OrderID=@OrderID;
END;
GO

-- 5.4. Tạo Stored Procedure xử lý thanh toán.
CREATE OR ALTER PROCEDURE dbo.usp_ProcessPayment
 @OrderID INT,@Amount DECIMAL(18,2),@PaymentMethod VARCHAR(20),@IsSuccess BIT=1,@TransactionCode VARCHAR(60)=NULL
AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 IF @Amount IS NULL OR @PaymentMethod IS NULL OR @IsSuccess IS NULL OR @Amount<=0 OR @PaymentMethod NOT IN ('Cash','BankTransfer','Card','EWallet') THROW 54005,N'Thanh toan khong hop le',1;
 BEGIN TRY
 BEGIN TRAN;
 DECLARE @Total DECIMAL(18,2),@Paid DECIMAL(18,2),@Status VARCHAR(20);
 SELECT @Total=TotalAmount,@Status=Status FROM dbo.SalesOrders WITH(UPDLOCK,HOLDLOCK) WHERE OrderID=@OrderID;
 IF @Total IS NULL OR @Status IN ('Cancelled','Completed') OR @Total=0
 BEGIN THROW 54006,N'Don hang khong the thanh toan',1; END;
 SELECT @Paid=COALESCE(SUM(Amount),0) FROM dbo.Payments WHERE OrderID=@OrderID AND PaymentStatus='Success';
 IF @IsSuccess=1 AND @Amount>@Total-@Paid
 BEGIN THROW 54007,N'So tien vuot qua so du phai thanh toan',1; END;
 IF @IsSuccess=1 AND @Paid+@Amount=@Total
 BEGIN
    IF NOT EXISTS (SELECT 1 FROM dbo.SalesOrderItems WHERE OrderID=@OrderID)
       THROW 54016,N'Đơn hàng không có sản phẩm',1;
    IF EXISTS (SELECT 1 FROM dbo.SalesOrderItems i JOIN dbo.Products p WITH(UPDLOCK,HOLDLOCK) ON p.ProductID=i.ProductID WHERE i.OrderID=@OrderID AND (p.StockQuantity<i.Quantity OR p.IsActive=0))
       THROW 54015,N'Không đủ tồn kho hoặc sản phẩm ngừng bán',1;
    DECLARE @Changes TABLE(ProductID INT,Quantity INT,QuantityBefore INT,QuantityAfter INT);
    UPDATE p SET StockQuantity=p.StockQuantity-i.Quantity, UpdatedAt=SYSDATETIME()
    OUTPUT inserted.ProductID,i.Quantity,deleted.StockQuantity,inserted.StockQuantity INTO @Changes(ProductID,Quantity,QuantityBefore,QuantityAfter)
    FROM dbo.Products p JOIN dbo.SalesOrderItems i ON p.ProductID=i.ProductID WHERE i.OrderID=@OrderID;
    INSERT dbo.StockTransactions(ProductID,TransactionType,Quantity,QuantityBefore,QuantityAfter,ReferenceType,ReferenceID)
    SELECT ProductID,N'OUT',Quantity,QuantityBefore,QuantityAfter,N'SalesOrder',@OrderID FROM @Changes;
 END;
 INSERT dbo.Payments(OrderID,Amount,PaymentMethod,PaymentStatus,TransactionCode)
 VALUES(@OrderID,@Amount,@PaymentMethod,CASE WHEN @IsSuccess=1 THEN 'Success' ELSE 'Failed' END,@TransactionCode);
 IF @IsSuccess=1
 UPDATE dbo.SalesOrders SET PaymentStatus=CASE WHEN @Paid+@Amount=@Total THEN 'Paid' ELSE 'Partial' END,
 Status=CASE WHEN @Paid+@Amount=@Total THEN 'Completed' ELSE 'Pending' END WHERE OrderID=@OrderID;
 COMMIT;
 END TRY
 BEGIN CATCH
 IF @@TRANCOUNT > 0 ROLLBACK;
 THROW;
 END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_CancelSalesOrder @OrderID INT
AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 BEGIN TRY
  BEGIN TRAN;
  IF NOT EXISTS (SELECT 1 FROM dbo.SalesOrders WITH(UPDLOCK,HOLDLOCK) WHERE OrderID=@OrderID AND Status=N'Pending' AND PaymentStatus=N'Unpaid')
   THROW 54017,N'Chỉ được hủy đơn chưa thanh toán. Đơn đã thu tiền cần xử lý hoàn tiền.',1;
  UPDATE dbo.SalesOrders SET Status=N'Cancelled',UpdatedAt=SYSDATETIME() WHERE OrderID=@OrderID;
  COMMIT;
 END TRY
 BEGIN CATCH
  IF @@TRANCOUNT>0 ROLLBACK;
  THROW;
 END CATCH;
END;
GO

-- 5.5. Tạo Stored Procedure tạo hóa đơn.
CREATE OR ALTER PROCEDURE dbo.usp_CreateInvoice @OrderID INT
AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 BEGIN TRY
 BEGIN TRAN;
 DECLARE @Total DECIMAL(18,2);
 SELECT @Total=TotalAmount FROM dbo.SalesOrders WITH(UPDLOCK,HOLDLOCK) WHERE OrderID=@OrderID AND PaymentStatus='Paid';
 IF @Total IS NULL BEGIN THROW 54008,N'Chi xuat hoa don cho don da thanh toan',1; END;
 IF EXISTS(SELECT 1 FROM dbo.Invoices WHERE OrderID=@OrderID)
 BEGIN THROW 54009,N'Don hang da co hoa don',1; END;
 INSERT dbo.Invoices(OrderID,TotalAmount) VALUES(@OrderID,@Total);
 COMMIT;
 END TRY
 BEGIN CATCH
 IF @@TRANCOUNT > 0 ROLLBACK;
 THROW;
 END CATCH;
 SELECT * FROM dbo.Invoices WHERE OrderID=@OrderID;
END;
GO

-- 5.6. Tạo Stored Procedure xử lý đổi trả và hoàn tiền.
CREATE OR ALTER PROCEDURE dbo.usp_ProcessReturnRefund
 @OrderID INT,@OrderItemID INT,@Quantity INT,@Reason NVARCHAR(500),@RefundMethod VARCHAR(20),@ReturnID INT OUTPUT
AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 IF @Quantity IS NULL OR @RefundMethod IS NULL OR @Quantity<=0 OR NULLIF(LTRIM(RTRIM(@Reason)),N'') IS NULL OR @RefundMethod NOT IN ('Cash','BankTransfer','Card','EWallet')
 THROW 54010,N'Thong tin doi tra khong hop le',1;
 BEGIN TRY
 BEGIN TRAN;
 DECLARE @OrderedQty INT,@UnitPrice DECIMAL(18,2),@Discount DECIMAL(18,2),@AlreadyReturned INT,@Refund DECIMAL(18,2),@Paid DECIMAL(18,2),@Refunded DECIMAL(18,2),@Total DECIMAL(18,2);
 SELECT @Total=TotalAmount FROM dbo.SalesOrders WITH(UPDLOCK,HOLDLOCK) WHERE OrderID=@OrderID AND Status=N'Completed' AND PaymentStatus IN ('Paid','Refunded') AND EXISTS (SELECT 1 FROM dbo.StockTransactions WHERE ReferenceType=N'SalesOrder' AND ReferenceID=@OrderID AND TransactionType=N'OUT');
 IF @Total IS NULL BEGIN THROW 54011,N'Don hang chua thanh toan',1; END;
 SELECT @OrderedQty=Quantity,@UnitPrice=UnitPrice,@Discount=DiscountAmount FROM dbo.SalesOrderItems WHERE OrderItemID=@OrderItemID AND OrderID=@OrderID;
 IF @OrderedQty IS NULL BEGIN THROW 54012,N'San pham khong thuoc don hang',1; END;
 SELECT @AlreadyReturned=COALESCE(SUM(ri.Quantity),0) FROM dbo.ReturnItems ri JOIN dbo.Returns r ON r.ReturnID=ri.ReturnID WHERE ri.OrderItemID=@OrderItemID AND r.ReturnStatus='Refunded';
 IF @Quantity>@OrderedQty-@AlreadyReturned BEGIN THROW 54013,N'So luong tra vuot so luong mua',1; END;
 SET @Refund=ROUND((@OrderedQty*@UnitPrice-@Discount)*(@AlreadyReturned+@Quantity)/@OrderedQty,2)-ROUND((@OrderedQty*@UnitPrice-@Discount)*@AlreadyReturned/@OrderedQty,2);
 SELECT @Paid=COALESCE(SUM(Amount),0) FROM dbo.Payments WHERE OrderID=@OrderID AND PaymentStatus='Success';
 SELECT @Refunded=COALESCE(SUM(RefundAmount),0) FROM dbo.Returns WHERE OrderID=@OrderID AND ReturnStatus='Refunded';
 IF @Refund>@Paid-@Refunded BEGIN THROW 54014,N'So tien hoan vuot so tien da thu',1; END;
 INSERT dbo.Returns(OrderID,Reason,ReturnStatus,RefundAmount,RefundMethod) VALUES(@OrderID,@Reason,'Refunded',@Refund,@RefundMethod);
 SET @ReturnID=CONVERT(INT,SCOPE_IDENTITY());
 INSERT dbo.ReturnItems(ReturnID,OrderItemID,Quantity,RefundAmount) VALUES(@ReturnID,@OrderItemID,@Quantity,@Refund);
 UPDATE dbo.SalesOrders SET PaymentStatus=CASE WHEN @Refunded+@Refund>=@Paid THEN 'Refunded' ELSE PaymentStatus END,
 UpdatedAt=SYSDATETIME() WHERE OrderID=@OrderID;
 DECLARE @Changes TABLE(ProductID INT,Quantity INT,QuantityBefore INT,QuantityAfter INT);
    UPDATE p SET StockQuantity=p.StockQuantity+@Quantity, UpdatedAt=SYSDATETIME()
 OUTPUT inserted.ProductID,@Quantity,deleted.StockQuantity,inserted.StockQuantity INTO @Changes(ProductID,Quantity,QuantityBefore,QuantityAfter)
 FROM dbo.Products p JOIN dbo.SalesOrderItems i ON p.ProductID=i.ProductID WHERE i.OrderItemID=@OrderItemID;
    INSERT dbo.StockTransactions(ProductID,TransactionType,Quantity,QuantityBefore,QuantityAfter,ReferenceType,ReferenceID)
    SELECT ProductID,N'IN',Quantity,QuantityBefore,QuantityAfter,N'Return',@ReturnID FROM @Changes;
 COMMIT;
 END TRY
 BEGIN CATCH
 IF @@TRANCOUNT > 0 ROLLBACK;
 THROW;
 END CATCH;
 SELECT * FROM dbo.Returns WHERE ReturnID=@ReturnID;
END;
GO


-- NHIỆM VỤ 6: TẠO VIEW VÀ DỮ LIỆU MẪU.

-- 6.1. Tạo View danh sách đơn hàng.
CREATE OR ALTER VIEW dbo.vw_SalesOrders AS
 SELECT o.OrderID,o.OrderCode,o.CustomerID,o.CreatedBy AS UserID,o.OrderDate,o.Status AS OrderStatus,o.PaymentStatus,o.TotalAmount,
 (SELECT COUNT(*) FROM dbo.SalesOrderItems i WHERE i.OrderID=o.OrderID) AS ProductCount
 FROM dbo.SalesOrders o;
GO

-- 6.2. Tạo View chi tiết đơn hàng.
CREATE OR ALTER VIEW dbo.vw_SalesOrderDetails AS
 SELECT o.OrderID,o.OrderCode,i.OrderItemID,i.ProductID,p.ProductName,i.Quantity,i.UnitPrice,i.DiscountAmount,i.LineTotal
 FROM dbo.SalesOrders o JOIN dbo.SalesOrderItems i ON i.OrderID=o.OrderID JOIN dbo.Products p ON p.ProductID=i.ProductID;
GO

-- 6.3. Tạo View lịch sử thanh toán.
CREATE OR ALTER VIEW dbo.vw_PaymentHistory AS
 SELECT p.PaymentID,p.OrderID,o.OrderCode,p.PaymentDate,p.Amount,p.PaymentMethod,p.PaymentStatus,p.TransactionCode
 FROM dbo.Payments p JOIN dbo.SalesOrders o ON o.OrderID=p.OrderID;
GO

-- =====================================================
-- THÀNH VIÊN 4 (PHẦN B): BÁO CÁO, DASHBOARD, DỮ LIỆU MẪU, KIỂM THỬ
-- Phụ thuộc: Products/Categories (TV2), SalesOrders/SalesOrderItems (TV5), Customers (TV4 phần A).
-- Báo cáo CHỈ tính các đơn có Status = N'Completed'.
-- =====================================================

-- 3.4. Lịch sử mua hàng của khách hàng
-- Kết quả 1: chi tiết các đơn (mọi trạng thái). Kết quả 2: tổng hợp (chỉ đơn Completed).
CREATE OR ALTER PROCEDURE dbo.usp_GetCustomerPurchaseHistory
    @CustomerID INT,
    @FromDate   DATE = NULL,
    @ToDate     DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Customers WHERE CustomerID = @CustomerID)
        THROW 53010, N'Không tìm thấy khách hàng.', 1;

    SELECT o.OrderID, o.OrderDate, o.Status,
           p.SKU, p.ProductName, oi.Quantity, oi.UnitPrice,
           oi.LineTotal AS LineTotal,
           o.TotalAmount AS OrderTotal
    FROM dbo.SalesOrders o
    JOIN dbo.SalesOrderItems oi ON oi.OrderID = o.OrderID
    JOIN dbo.Products p         ON p.ProductID = oi.ProductID
    WHERE o.CustomerID = @CustomerID
      AND (@FromDate IS NULL OR o.OrderDate >= @FromDate)
      AND (@ToDate   IS NULL OR o.OrderDate <  DATEADD(DAY, 1, @ToDate))
    ORDER BY o.OrderDate DESC, o.OrderID DESC;

    SELECT c.CustomerID, c.FullName, c.Phone,
           COUNT(o.OrderID)              AS TotalOrders,
           ISNULL(SUM(o.TotalAmount), 0) AS TotalSpent,
           MAX(o.OrderDate)              AS LastOrderDate
    FROM dbo.Customers c
    LEFT JOIN dbo.SalesOrders o
           ON o.CustomerID = c.CustomerID
          AND o.Status = N'Completed'
          AND (@FromDate IS NULL OR o.OrderDate >= @FromDate)
          AND (@ToDate   IS NULL OR o.OrderDate <  DATEADD(DAY, 1, @ToDate))
    WHERE c.CustomerID = @CustomerID
    GROUP BY c.CustomerID, c.FullName, c.Phone;
END
GO

-- 3.5. Thống kê khách hàng (3 kết quả: tổng quan, theo loại khách, theo giới tính)
CREATE OR ALTER PROCEDURE dbo.usp_GetCustomerStatistics
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        COUNT(*)                                                             AS TotalCustomers,
        SUM(CASE WHEN IsActive = 1 THEN 1 ELSE 0 END)                        AS ActiveCustomers,
        SUM(CASE WHEN IsActive = 0 THEN 1 ELSE 0 END)                        AS InactiveCustomers,
        SUM(CASE WHEN YEAR(CreatedAt) = YEAR(SYSDATETIME())
                  AND MONTH(CreatedAt) = MONTH(SYSDATETIME()) THEN 1 ELSE 0 END) AS NewCustomersThisMonth,
        (SELECT COUNT(DISTINCT CustomerID) FROM dbo.SalesOrders
          WHERE Status = N'Completed' AND CustomerID IS NOT NULL)            AS CustomersWithPurchase,
        (SELECT ISNULL(SUM(TotalAmount), 0) FROM dbo.SalesOrders
          WHERE Status = N'Completed' AND CustomerID IS NOT NULL)            AS RevenueFromCustomers
    FROM dbo.Customers;

    SELECT CustomerType, COUNT(*) AS Total
    FROM dbo.Customers
    GROUP BY CustomerType
    ORDER BY Total DESC;

    SELECT ISNULL(Gender, N'Chưa rõ') AS Gender, COUNT(*) AS Total
    FROM dbo.Customers
    GROUP BY ISNULL(Gender, N'Chưa rõ');
END
GO

-- =====================================================
-- NHIỆM VỤ 4: VIEW BÁO CÁO
-- =====================================================

-- 4.1. Doanh thu theo ngày
CREATE OR ALTER VIEW dbo.vw_RevenueByDay
AS
SELECT CAST(o.OrderDate AS DATE)  AS OrderDay,
       COUNT(o.OrderID)           AS TotalOrders,
       SUM(o.TotalAmount)         AS Revenue,
       AVG(o.TotalAmount)         AS AvgOrderValue
FROM dbo.SalesOrders o
WHERE o.Status = N'Completed'
GROUP BY CAST(o.OrderDate AS DATE);
GO

-- 4.2. Doanh thu theo tháng
CREATE OR ALTER VIEW dbo.vw_RevenueByMonth
AS
SELECT YEAR(o.OrderDate)          AS [Year],
       MONTH(o.OrderDate)         AS [Month],
       COUNT(o.OrderID)           AS TotalOrders,
       SUM(o.TotalAmount)         AS Revenue,
       AVG(o.TotalAmount)         AS AvgOrderValue
FROM dbo.SalesOrders o
WHERE o.Status = N'Completed'
GROUP BY YEAR(o.OrderDate), MONTH(o.OrderDate);
GO

-- 4.3. Sản phẩm bán chạy
CREATE OR ALTER VIEW dbo.vw_TopSellingProducts
AS
SELECT p.ProductID, p.SKU, p.ProductName,
       SUM(oi.Quantity)                  AS TotalQuantitySold,
       SUM(oi.LineTotal)   AS TotalRevenue,
       COUNT(DISTINCT o.OrderID)         AS TotalOrders,
       RANK() OVER (ORDER BY SUM(oi.Quantity) DESC) AS SalesRank
FROM dbo.SalesOrderItems oi
JOIN dbo.SalesOrders o ON o.OrderID = oi.OrderID AND o.Status = N'Completed'
JOIN dbo.Products p    ON p.ProductID = oi.ProductID
GROUP BY p.ProductID, p.SKU, p.ProductName;
GO

-- 4.4. Khách hàng mua nhiều nhất
CREATE OR ALTER VIEW dbo.vw_TopCustomers
AS
SELECT c.CustomerID, c.FullName, c.Phone, c.CustomerType,
       COUNT(o.OrderID)                  AS TotalOrders,
       SUM(o.TotalAmount)                AS TotalSpent,
       MAX(o.OrderDate)                  AS LastOrderDate,
       RANK() OVER (ORDER BY SUM(o.TotalAmount) DESC) AS SpendingRank
FROM dbo.Customers c
JOIN dbo.SalesOrders o ON o.CustomerID = c.CustomerID AND o.Status = N'Completed'
GROUP BY c.CustomerID, c.FullName, c.Phone, c.CustomerType;
GO

-- 4.5. Tình trạng tồn kho (StockValue tính theo GIÁ NHẬP = giá trị vốn tồn kho)
CREATE OR ALTER VIEW dbo.vw_InventoryStatus
AS
SELECT p.ProductID, p.SKU, p.ProductName, p.PurchasePrice, p.SellingPrice,
       p.StockQuantity, p.MinStockLevel,
       p.StockQuantity * p.PurchasePrice AS StockValue,
       CASE WHEN p.StockQuantity = 0                THEN N'Hết hàng'
            WHEN p.StockQuantity <= p.MinStockLevel THEN N'Sắp hết'
            ELSE N'Còn hàng' END AS StockStatus
FROM dbo.Products p
WHERE p.IsActive = 1;
GO

-- 4.6. Dữ liệu Dashboard
-- (a) Số liệu tổng quan (1 dòng)
CREATE OR ALTER VIEW dbo.vw_DashboardSummary
AS
SELECT
    (SELECT ISNULL(SUM(TotalAmount), 0) FROM dbo.SalesOrders
      WHERE Status = N'Completed' AND CAST(OrderDate AS DATE) = CAST(SYSDATETIME() AS DATE))  AS RevenueToday,
    (SELECT COUNT(*) FROM dbo.SalesOrders
      WHERE Status = N'Completed' AND CAST(OrderDate AS DATE) = CAST(SYSDATETIME() AS DATE))  AS OrdersToday,
    (SELECT ISNULL(SUM(TotalAmount), 0) FROM dbo.SalesOrders
      WHERE Status = N'Completed' AND YEAR(OrderDate) = YEAR(SYSDATETIME())
        AND MONTH(OrderDate) = MONTH(SYSDATETIME()))                                          AS RevenueThisMonth,
    (SELECT COUNT(*) FROM dbo.SalesOrders
      WHERE Status = N'Completed' AND YEAR(OrderDate) = YEAR(SYSDATETIME())
        AND MONTH(OrderDate) = MONTH(SYSDATETIME()))                                          AS OrdersThisMonth,
    (SELECT COUNT(*) FROM dbo.Customers WHERE IsActive = 1)                                   AS TotalCustomers,
    (SELECT COUNT(*) FROM dbo.Customers
      WHERE YEAR(CreatedAt) = YEAR(SYSDATETIME()) AND MONTH(CreatedAt) = MONTH(SYSDATETIME())) AS NewCustomersThisMonth,
    (SELECT COUNT(*) FROM dbo.Products WHERE IsActive = 1)                                    AS TotalProducts,
    (SELECT COUNT(*) FROM dbo.vw_InventoryStatus WHERE StockStatus = N'Sắp hết')              AS LowStockProducts,
    (SELECT COUNT(*) FROM dbo.vw_InventoryStatus WHERE StockStatus = N'Hết hàng')             AS OutOfStockProducts,
    (SELECT ISNULL(SUM(StockValue), 0) FROM dbo.vw_InventoryStatus)                           AS TotalStockValue;
GO

-- (b) Top 5 sản phẩm bán chạy cho Dashboard
CREATE OR ALTER VIEW dbo.vw_DashboardTopProducts
AS
SELECT TOP (5) ProductID, SKU, ProductName, TotalQuantitySold, TotalRevenue
FROM dbo.vw_TopSellingProducts
ORDER BY TotalQuantitySold DESC;
GO

-- (c) Doanh thu 7 ngày gần nhất (đủ 7 ngày, ngày không bán = 0) cho biểu đồ
CREATE OR ALTER VIEW dbo.vw_DashboardRevenue7Days
AS
SELECT d.[Day] AS OrderDay,
       ISNULL(r.TotalOrders, 0) AS TotalOrders,
       ISNULL(r.Revenue, 0)     AS Revenue
FROM (VALUES (CAST(SYSDATETIME() AS DATE)),
             (CAST(DATEADD(DAY, -1, SYSDATETIME()) AS DATE)),
             (CAST(DATEADD(DAY, -2, SYSDATETIME()) AS DATE)),
             (CAST(DATEADD(DAY, -3, SYSDATETIME()) AS DATE)),
             (CAST(DATEADD(DAY, -4, SYSDATETIME()) AS DATE)),
             (CAST(DATEADD(DAY, -5, SYSDATETIME()) AS DATE)),
             (CAST(DATEADD(DAY, -6, SYSDATETIME()) AS DATE))) AS d([Day])
LEFT JOIN dbo.vw_RevenueByDay r ON r.OrderDay = d.[Day];
GO

-- (d) Stored procedure gom toàn bộ dữ liệu Dashboard (5 kết quả)
CREATE OR ALTER PROCEDURE dbo.usp_GetDashboardData
AS
BEGIN
    SET NOCOUNT ON;
    SELECT * FROM dbo.vw_DashboardSummary;                                      -- 1: tổng quan
    SELECT * FROM dbo.vw_DashboardRevenue7Days ORDER BY OrderDay;               -- 2: doanh thu 7 ngày
    SELECT * FROM dbo.vw_DashboardTopProducts ORDER BY TotalQuantitySold DESC;  -- 3: top sản phẩm
    SELECT TOP (5) * FROM dbo.vw_TopCustomers ORDER BY TotalSpent DESC;         -- 4: top khách hàng
    SELECT TOP (10) ProductID, SKU, ProductName, StockQuantity, MinStockLevel, StockStatus
    FROM dbo.vw_InventoryStatus
    WHERE StockStatus <> N'Còn hàng'
    ORDER BY StockQuantity;                                                      -- 5: cảnh báo tồn kho
END
GO

-- =====================================================
-- NHIỆM VỤ 5: DỮ LIỆU MẪU
-- =====================================================

-- 5.1. Dữ liệu mẫu khách hàng (bỏ qua nếu SĐT đã tồn tại)
INSERT INTO dbo.Customers (FullName, Phone, Email, Address, Gender, DateOfBirth, CustomerType, LoyaltyPoints)
SELECT v.FullName, v.Phone, v.Email, v.Address, v.Gender, v.DateOfBirth, v.CustomerType, v.LoyaltyPoints
FROM (VALUES
    (N'Nguyễn Văn An',   '0901234561', 'an.nguyen@example.com',   N'12 Lê Lợi, Quận 1, TP.HCM',        N'Nam', CAST('1990-03-15' AS DATE), N'VIP',        500),
    (N'Trần Thị Bình',   '0901234562', 'binh.tran@example.com',   N'45 Nguyễn Huệ, Quận 1, TP.HCM',    N'Nữ',  CAST('1992-07-20' AS DATE), N'Thân thiết', 220),
    (N'Lê Hoàng Cường',  '0901234563', 'cuong.le@example.com',    N'78 Hai Bà Trưng, Hà Nội',          N'Nam', CAST('1985-11-02' AS DATE), N'Thường',      40),
    (N'Phạm Thu Dung',   '0901234564', 'dung.pham@example.com',   N'9 Trần Phú, Đà Nẵng',              N'Nữ',  CAST('1995-01-30' AS DATE), N'Thường',      60),
    (N'Hoàng Minh Đức',  '0901234565', 'duc.hoang@example.com',   N'23 Pasteur, Quận 3, TP.HCM',       N'Nam', CAST('1988-09-09' AS DATE), N'Thân thiết', 180),
    (N'Vũ Ngọc Hà',      '0901234566', 'ha.vu@example.com',       N'101 Láng Hạ, Hà Nội',              N'Nữ',  CAST('1993-05-12' AS DATE), N'Thường',      25),
    (N'Đặng Quốc Huy',   '0901234567', NULL,                      N'5 Lý Thường Kiệt, Huế',            N'Nam', CAST('1991-12-25' AS DATE), N'Thường',       0),
    (N'Bùi Khánh Linh',  '0901234568', 'linh.bui@example.com',    N'66 Võ Văn Tần, Quận 3, TP.HCM',    N'Nữ',  CAST('1997-04-18' AS DATE), N'VIP',        410),
    (N'Ngô Thanh Sơn',   '0901234569', 'son.ngo@example.com',     N'88 Điện Biên Phủ, Hải Phòng',      N'Nam', CAST('1987-08-08' AS DATE), N'Thường',      15),
    (N'Đỗ Mai Phương',   '0901234570', 'phuong.do@example.com',   N'34 Bạch Đằng, Cần Thơ',            N'Nữ',  CAST('1994-02-14' AS DATE), N'Thân thiết', 150)
) AS v(FullName, Phone, Email, Address, Gender, DateOfBirth, CustomerType, LoyaltyPoints)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Customers c WHERE c.Phone = v.Phone);
GO

-- 5.2. Dữ liệu cấu hình cửa hàng (LowStockThreshold khớp mặc định 10 của Products.MinStockLevel)
MERGE dbo.AppSettings AS t
USING (VALUES
    (N'StoreName',          N'Cửa hàng Tạp hóa ABC',            N'Tên cửa hàng'),
    (N'StoreAddress',       N'123 Nguyễn Trãi, Hà Nội',         N'Địa chỉ cửa hàng'),
    (N'StorePhone',         N'0241234567',                      N'Số điện thoại cửa hàng'),
    (N'StoreEmail',         N'contact@cuahangabc.vn',           N'Email liên hệ'),
    (N'Currency',           N'VND',                             N'Đơn vị tiền tệ'),
    (N'TaxRate',            N'8',                               N'Thuế VAT (%)'),
    (N'LowStockThreshold',  N'10',                              N'Ngưỡng cảnh báo sắp hết hàng mặc định'),
    (N'PointsPerAmount',    N'10000',                           N'Số tiền (VND) để tích 1 điểm'),
    (N'ReceiptFooter',      N'Cảm ơn quý khách, hẹn gặp lại!',  N'Lời cảm ơn cuối hóa đơn'),
    (N'DateFormat',         N'dd/MM/yyyy',                      N'Định dạng ngày hiển thị')
) AS s(SettingKey, SettingValue, Description)
ON t.SettingKey = s.SettingKey
WHEN NOT MATCHED THEN
    INSERT (SettingKey, SettingValue, Description) VALUES (s.SettingKey, s.SettingValue, s.Description);
GO

-- Đơn hàng mẫu CHỈ để test báo cáo: dùng sản phẩm thật của TV2 (theo SKU), chỉ chèn khi chưa có đơn nào.
-- Số lượng tồn kho KHÔNG bị trừ vì đây chỉ là dữ liệu minh họa cho báo cáo.
IF NOT EXISTS (SELECT 1 FROM dbo.SalesOrders) AND EXISTS (SELECT 1 FROM dbo.Products)
BEGIN
    DECLARE @c1 INT = (SELECT CustomerID FROM dbo.Customers WHERE Phone = '0901234561');
    DECLARE @c2 INT = (SELECT CustomerID FROM dbo.Customers WHERE Phone = '0901234562');
    DECLARE @c3 INT = (SELECT CustomerID FROM dbo.Customers WHERE Phone = '0901234568');

    INSERT INTO dbo.SalesOrders (CustomerID, OrderDate, Status) VALUES
        (@c1, DATEADD(DAY,  0, SYSDATETIME()), N'Completed'),
        (@c1, DATEADD(DAY, -1, SYSDATETIME()), N'Completed'),
        (@c2, DATEADD(DAY, -2, SYSDATETIME()), N'Completed'),
        (@c3, DATEADD(DAY, -3, SYSDATETIME()), N'Completed'),
        (@c3, DATEADD(DAY, -5, SYSDATETIME()), N'Completed'),
        (@c2, DATEADD(DAY, -6, SYSDATETIME()), N'Cancelled');

    ;WITH o AS (SELECT OrderID, ROW_NUMBER() OVER (ORDER BY OrderID) AS n FROM dbo.SalesOrders)
    INSERT INTO dbo.SalesOrderItems (OrderID, ProductID, Quantity, UnitPrice)
    SELECT o.OrderID, p.ProductID, v.Qty, p.SellingPrice
    FROM (VALUES
        (1, N'PHONE-001', 1), (1, N'ACC-002', 2),
        (2, N'PC-004',    1), (2, N'PC-005',  1),
        (3, N'HOME-001',  1), (3, N'HOME-003', 2),
        (4, N'ACC-001',   2), (4, N'ACC-003', 1),
        (5, N'OFF-001',   5), (5, N'OFF-002', 3),
        (6, N'PHONE-003', 1), (6, N'ACC-002', 1)
    ) AS v(n, SKU, Qty)
    JOIN o ON o.n = v.n
    JOIN dbo.Products p ON p.SKU = v.SKU;

    UPDATE o
    SET TotalAmount = x.Total
    FROM dbo.SalesOrders o
    JOIN (SELECT OrderID, SUM(LineTotal) AS Total FROM dbo.SalesOrderItems GROUP BY OrderID) x
      ON x.OrderID = o.OrderID;
END
GO

-- 6.4. Thêm dữ liệu mẫu đơn hàng.
-- 6.5. Thêm dữ liệu mẫu thanh toán.
IF NOT EXISTS (SELECT 1 FROM dbo.SalesOrders WHERE Note=N'Dữ liệu mẫu TV5')
BEGIN
 DECLARE @OrderID INT,@ProductID INT,@Name NVARCHAR(200),@Price DECIMAL(18,2);
 SELECT TOP(1) @ProductID=ProductID,@Name=ProductName,@Price=SellingPrice FROM dbo.Products WHERE IsActive=1 AND StockQuantity>=2 AND SellingPrice>0 ORDER BY ProductID;
 IF @ProductID IS NOT NULL
 BEGIN
  BEGIN TRY
   BEGIN TRAN;
   EXEC dbo.usp_CreateSalesOrder @Notes=N'Dữ liệu mẫu TV5',@OrderID=@OrderID OUTPUT;
   EXEC dbo.usp_AddSalesOrderItem @OrderID,@ProductID,@Name,2,@Price;
   DECLARE @Amount DECIMAL(18,2)=2*@Price;
   EXEC dbo.usp_ProcessPayment @OrderID,@Amount,'Cash';
   EXEC dbo.usp_CreateInvoice @OrderID;
   COMMIT;
  END TRY
  BEGIN CATCH
   IF @@TRANCOUNT>0 ROLLBACK;
   THROW;
  END CATCH;
 END;
END;
GO
-- NHIỆM VỤ 7: KIỂM TRA VÀ KIỂM THỬ.
-- 7.1. Kiểm tra tạo đơn hàng.
-- 7.2. Kiểm tra tính tổng tiền.
-- 7.3. Kiểm tra thanh toán thành công và thất bại.
-- 7.4. Kiểm tra tạo hóa đơn.
-- 7.5. Kiểm tra đổi trả và hoàn tiền.
-- 7.6. Kiểm tra Transaction khi bán hàng.
DECLARE @OrderID INT,@ProductID INT,@Name NVARCHAR(200),@Price DECIMAL(18,2),@Before INT,@ItemID INT,@ReturnID INT;
SELECT TOP(1) @ProductID=ProductID,@Name=ProductName,@Price=SellingPrice,@Before=StockQuantity FROM dbo.Products WHERE IsActive=1 AND StockQuantity>=2 AND SellingPrice>0 ORDER BY ProductID;
IF @ProductID IS NOT NULL
BEGIN
 BEGIN TRY
  BEGIN TRAN;
  EXEC dbo.usp_CreateSalesOrder @OrderID=@OrderID OUTPUT;
  EXEC dbo.usp_AddSalesOrderItem @OrderID,@ProductID,@Name,1,@Price;
  EXEC dbo.usp_CalculateOrderTotal @OrderID;
  EXEC dbo.usp_ProcessPayment @OrderID,@Price,'Cash',0;
  SELECT CASE WHEN EXISTS(SELECT 1 FROM dbo.Payments WHERE OrderID=@OrderID AND PaymentStatus='Failed') AND (SELECT StockQuantity FROM dbo.Products WHERE ProductID=@ProductID)=@Before THEN 'PASS' ELSE 'FAIL' END AS Test_FailedPayment;
  EXEC dbo.usp_ProcessPayment @OrderID,@Price,'Cash';
  SELECT CASE WHEN (SELECT StockQuantity FROM dbo.Products WHERE ProductID=@ProductID)=@Before-1 AND EXISTS(SELECT 1 FROM dbo.SalesOrders WHERE OrderID=@OrderID AND Status='Completed' AND TotalAmount=@Price) THEN 'PASS' ELSE 'FAIL' END AS Test_Payment;
  EXEC dbo.usp_CreateInvoice @OrderID;
  SELECT CASE WHEN EXISTS(SELECT 1 FROM dbo.Invoices WHERE OrderID=@OrderID AND TotalAmount=@Price) THEN 'PASS' ELSE 'FAIL' END AS Test_Invoice;
  SELECT @ItemID=OrderItemID FROM dbo.SalesOrderItems WHERE OrderID=@OrderID;
  EXEC dbo.usp_ProcessReturnRefund @OrderID,@ItemID,1,N'Kiểm thử','Cash',@ReturnID OUTPUT;
  SELECT CASE WHEN (SELECT StockQuantity FROM dbo.Products WHERE ProductID=@ProductID)=@Before AND EXISTS(SELECT 1 FROM dbo.Returns WHERE ReturnID=@ReturnID AND RefundAmount=@Price) THEN 'PASS' ELSE 'FAIL' END AS Test_Return;
  ROLLBACK;
  SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM dbo.SalesOrders WHERE OrderID=@OrderID) AND NOT EXISTS(SELECT 1 FROM dbo.StockTransactions WHERE ReferenceType=N'SalesOrder' AND ReferenceID=@OrderID) THEN 'PASS' ELSE 'FAIL' END AS Test_Rollback;
 END TRY
 BEGIN CATCH
  IF @@TRANCOUNT>0 ROLLBACK;
  THROW;
 END CATCH;
END;
GO

-- 5.3. Nhật ký hoạt động (thêm log mẫu nếu bảng còn trống)

IF NOT EXISTS (SELECT 1 FROM dbo.AuditLogs)
BEGIN
    INSERT INTO dbo.AuditLogs
        (UserID, UserName, ActionType, TableName, RecordID, Description)
    VALUES
        (NULL, N'SYSTEM', N'SYSTEM', N'AppSettings', NULL,
         N'Khởi tạo dữ liệu cấu hình hệ thống');
END
GO

SELECT TOP (20) LogID, UserID, Action, TableName, RecordID, Description, CreatedAt
FROM dbo.AuditLogs
ORDER BY LogID DESC;
GO

-- =====================================================
-- NHIỆM VỤ 6: KIỂM TRA VÀ KIỂM THỬ (PASS/FAIL, chạy lại được: tự dọn khách hàng test)
-- =====================================================

-- 6.1. Kiểm tra tìm kiếm / thêm / cập nhật khách hàng và các trường hợp lỗi.
SET NOCOUNT ON;
DECLARE @R TABLE (
    TestNo VARCHAR(10), Description NVARCHAR(200), Expected NVARCHAR(50), Actual NVARCHAR(50),
    Result AS (CASE WHEN Expected = Actual THEN 'PASS' ELSE 'FAIL' END));
DECLARE @F TABLE (CustomerID INT, FullName NVARCHAR(100), Phone VARCHAR(15), Email VARCHAR(100), Address NVARCHAR(255),
                  Gender NVARCHAR(10), DateOfBirth DATE, CustomerType NVARCHAR(20), LoyaltyPoints INT, IsActive BIT,
                  CreatedAt DATETIME2(0), TotalRows INT);
DECLARE @NewID INT;

-- Dọn dữ liệu test của lần chạy trước (nếu có).
DELETE FROM dbo.AuditLogs WHERE TableName = N'Customers'
   AND RecordID IN (SELECT CAST(CustomerID AS NVARCHAR(50)) FROM dbo.Customers WHERE Phone = '0988000111');
DELETE FROM dbo.Customers WHERE Phone = '0988000111';

DELETE FROM @F; INSERT @F EXEC dbo.usp_SearchCustomers @Keyword = N'Nguyễn';
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.1.1', N'Tìm theo tên "Nguyễn" có kết quả', N'OK', CASE WHEN (SELECT COUNT(*) FROM @F) >= 1 THEN N'OK' ELSE N'EMPTY' END);

DELETE FROM @F; INSERT @F EXEC dbo.usp_SearchCustomers @Keyword = '090123456';
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.1.2', N'Tìm theo SĐT "090123456" ra ít nhất 9 khách mẫu', N'OK', CASE WHEN (SELECT COUNT(*) FROM @F) >= 9 THEN N'OK' ELSE N'THIEU' END);

DELETE FROM @F; INSERT @F EXEC dbo.usp_SearchCustomers @CustomerType = N'VIP';
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.1.3', N'Lọc khách VIP ra ít nhất 2 khách mẫu', N'OK', CASE WHEN (SELECT COUNT(*) FROM @F) >= 2 THEN N'OK' ELSE N'THIEU' END);

EXEC dbo.usp_AddCustomer @FullName = N'Khách Test', @Phone = '0988000111',
     @Email = 'test.kh@example.com', @NewCustomerID = @NewID OUTPUT;
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.1.4', N'Thêm khách hàng mới thành công', N'1',
        CAST((SELECT COUNT(*) FROM dbo.Customers WHERE CustomerID = @NewID) AS NVARCHAR(10)));

EXEC dbo.usp_UpdateCustomer @CustomerID = @NewID, @FullName = N'Khách Test (đã sửa)', @Phone = '0988000111',
     @Email = 'test.kh@example.com', @Address = N'Địa chỉ mới', @CustomerType = N'Thân thiết';
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.1.5', N'Cập nhật loại khách hàng thành "Thân thiết"', N'Thân thiết',
        (SELECT CustomerType FROM dbo.Customers WHERE CustomerID = @NewID));
INSERT @R (TestNo, Description, Expected, Actual)
VALUES ('6.1.6', N'Thêm/sửa khách hàng ghi đủ 2 dòng nhật ký', N'2',
        CAST((SELECT COUNT(*) FROM dbo.AuditLogs WHERE TableName = N'Customers' AND RecordID = CAST(@NewID AS NVARCHAR(50))) AS NVARCHAR(10)));

BEGIN TRY
    EXEC dbo.usp_AddCustomer @FullName = N'Trùng SĐT', @Phone = '0988000111';
    INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.7', N'Thêm khách trùng SĐT phải bị chặn', N'53004', N'NO ERROR');
END TRY
BEGIN CATCH
    INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.7', N'Thêm khách trùng SĐT phải bị chặn', N'53004', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
END CATCH;

BEGIN TRY
    EXEC dbo.usp_AddCustomer @FullName = N'SĐT sai', @Phone = '12ab';
    INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.8', N'SĐT sai định dạng phải bị chặn', N'53002', N'NO ERROR');
END TRY
BEGIN CATCH
    INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.8', N'SĐT sai định dạng phải bị chặn', N'53002', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
END CATCH;

BEGIN TRY
    EXEC dbo.usp_AddCustomer @FullName = N'Email sai', @Phone = '0988000222', @Email = 'khong-hop-le';
    INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.9', N'Email sai định dạng phải bị chặn', N'53003', N'NO ERROR');
END TRY
BEGIN CATCH
    INSERT @R (TestNo, Description, Expected, Actual) VALUES ('6.1.9', N'Email sai định dạng phải bị chặn', N'53003', CAST(ERROR_NUMBER() AS NVARCHAR(10)));
END CATCH;

-- Dọn dữ liệu test.
DELETE FROM dbo.AuditLogs WHERE TableName = N'Customers' AND RecordID = CAST(@NewID AS NVARCHAR(50));
DELETE FROM dbo.Customers WHERE CustomerID = @NewID;

SELECT * FROM @R ORDER BY LEN(TestNo), TestNo;
GO

-- 6.2. Kiểm tra lịch sử mua hàng và thống kê khách hàng
PRINT N'--- 6.2 Lịch sử mua hàng ---';
DECLARE @TestCustomer INT = (SELECT CustomerID FROM dbo.Customers WHERE Phone = '0901234561');
EXEC dbo.usp_GetCustomerPurchaseHistory @CustomerID = @TestCustomer;
EXEC dbo.usp_GetCustomerStatistics;
GO

-- 6.3. Kiểm tra báo cáo doanh thu
PRINT N'--- 6.3 Doanh thu theo ngày ---';
SELECT * FROM dbo.vw_RevenueByDay ORDER BY OrderDay DESC;
PRINT N'--- 6.3 Doanh thu theo tháng ---';
SELECT * FROM dbo.vw_RevenueByMonth ORDER BY [Year] DESC, [Month] DESC;
PRINT N'--- 6.3 Sản phẩm bán chạy ---';
SELECT * FROM dbo.vw_TopSellingProducts ORDER BY SalesRank;
PRINT N'--- 6.3 Khách hàng mua nhiều nhất ---';
SELECT * FROM dbo.vw_TopCustomers ORDER BY SpendingRank;
PRINT N'--- 6.3 Tình trạng tồn kho ---';
SELECT * FROM dbo.vw_InventoryStatus ORDER BY StockQuantity;
GO

-- Đối chiếu: tổng doanh thu theo view phải bằng tổng đơn hoàn thành; tổng tiền đơn phải bằng tổng chi tiết đơn.
SELECT CASE WHEN a.RevenueFromView = a.RevenueFromOrders THEN 'PASS' ELSE 'FAIL' END AS Result_DoiChieuDoanhThu,
       a.RevenueFromView, a.RevenueFromOrders
FROM (SELECT (SELECT CAST(ISNULL(SUM(Revenue), 0) AS DECIMAL(18,2)) FROM dbo.vw_RevenueByDay) AS RevenueFromView,
             (SELECT CAST(ISNULL(SUM(TotalAmount), 0) AS DECIMAL(18,2)) FROM dbo.SalesOrders WHERE Status = N'Completed') AS RevenueFromOrders) a;

SELECT CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS Result_TongTienDonKhopChiTiet,
       COUNT(*) AS SoDonLech
FROM dbo.SalesOrders o
WHERE EXISTS (SELECT 1 FROM dbo.SalesOrderItems oi WHERE oi.OrderID = o.OrderID)
  AND o.TotalAmount <> (SELECT SUM(oi.LineTotal) FROM dbo.SalesOrderItems oi WHERE oi.OrderID = o.OrderID);
GO

-- 6.4. Kiểm tra dữ liệu Dashboard
PRINT N'--- 6.4 Dashboard ---';
EXEC dbo.usp_GetDashboardData;
GO

-- Kiểm tra cấu hình
SELECT * FROM dbo.AppSettings ORDER BY SettingKey;
GO


-- =====================================================
-- PHẦN CUỐI: TÍCH HỢP VÀ KIỂM THỬ DATABASE
-- THÀNH VIÊN: CẢ NHÓM 5 NGƯỜI
-- =====================================================

-- NHIỆM VỤ 1: KIỂM TRA CẤU TRÚC DATABASE.

-- 1.1. Kiểm tra danh sách các bảng.
SELECT s.name AS SchemaName, t.name AS TableName, t.create_date
FROM sys.tables t JOIN sys.schemas s ON s.schema_id = t.schema_id
ORDER BY t.name;
GO

-- 1.2. Kiểm tra khóa chính và khóa ngoại.
SELECT OBJECT_NAME(parent_object_id) AS TableName, name AS ConstraintName, type_desc
FROM sys.objects
WHERE type IN ('PK', 'F')
ORDER BY TableName, type_desc, ConstraintName;
GO

-- 1.3. Kiểm tra các mối quan hệ giữa các bảng.
SELECT OBJECT_NAME(fk.parent_object_id)     AS ChildTable,
       COL_NAME(fkc.parent_object_id, fkc.parent_column_id)         AS ChildColumn,
       OBJECT_NAME(fk.referenced_object_id) AS ParentTable,
       COL_NAME(fkc.referenced_object_id, fkc.referenced_column_id) AS ParentColumn,
       fk.delete_referential_action_desc    AS OnDelete
FROM sys.foreign_keys fk
JOIN sys.foreign_key_columns fkc ON fkc.constraint_object_id = fk.object_id
ORDER BY ChildTable, ParentTable;
GO

-- 1.4. Kiểm tra kiểu dữ liệu và các ràng buộc.
SELECT OBJECT_NAME(parent_object_id) AS TableName, name AS ConstraintName, definition
FROM sys.check_constraints
ORDER BY TableName, ConstraintName;
GO


-- NHIỆM VỤ 2: KIỂM TRA NGHIỆP VỤ TOÀN HỆ THỐNG.

-- 2.1. Kiểm tra đăng nhập và phân quyền.   (dùng test TV1, nhiệm vụ 5)

-- 2.2. Kiểm tra quản lý sản phẩm.          (dùng test TV2, nhiệm vụ 6)

-- 2.3. Kiểm tra nhập hàng và tồn kho.
SELECT * FROM dbo.vw_InventoryList;
SELECT * FROM dbo.vw_StockTransactionHistory;
GO

-- 2.4. Kiểm tra quản lý khách hàng.        (dùng test TV4, nhiệm vụ 6)

-- 2.5. Kiểm tra tạo đơn hàng và thanh toán.
SELECT * FROM dbo.vw_SalesOrders;
SELECT * FROM dbo.vw_PaymentHistory;
GO

-- 2.6. Kiểm tra báo cáo doanh thu.         (dùng test TV4, nhiệm vụ 6.3)


-- NHIỆM VỤ 3: KIỂM TRA KẾT NỐI VỚI WINDOWS FORMS.
-- Chuỗi kết nối dùng chung cho cả nhóm: Initial Catalog=QuanLyBanHang (KHÔNG còn StoreManagementDB).

-- 3.1. Kiểm tra kết nối SQL Server bằng C#.

-- 3.2. Kiểm tra chức năng hiển thị dữ liệu.

-- 3.3. Kiểm tra chức năng thêm dữ liệu.

-- 3.4. Kiểm tra chức năng cập nhật dữ liệu.

-- 3.5. Kiểm tra chức năng tìm kiếm dữ liệu.

-- 3.6. Kiểm tra xử lý lỗi khi kết nối Database.


-- NHIỆM VỤ 4: SAO LƯU VÀ PHỤC HỒI DATABASE.

-- 4.1. Tạo bản Backup Database.
-- BACKUP DATABASE QuanLyBanHang TO DISK = N'C:\Backup\QuanLyBanHang.bak' WITH COPY_ONLY, CHECKSUM;

-- 4.2. Kiểm tra khả năng Restore Database.
-- RESTORE VERIFYONLY FROM DISK = N'C:\Backup\QuanLyBanHang.bak' WITH CHECKSUM;

-- 4.3. Tổng hợp và bàn giao toàn bộ SQL Script.


-- =====================================================
-- KẾT THÚC PHẦN XÂY DỰNG DATABASE QUẢN LÝ BÁN HÀNG
-- =====================================================


GO
-- Pending orders query (after schema creation).
SELECT OrderID, OrderCode, CustomerID, Status, PaymentStatus, TotalAmount
FROM dbo.SalesOrders
WHERE Status = 'Pending' AND PaymentStatus IN ('Unpaid', 'Partial')
ORDER BY OrderID DESC;
GO
