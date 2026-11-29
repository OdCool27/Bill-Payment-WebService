IF DB_NAME() <> N'BillPaymentPartners'
BEGIN
    RAISERROR('Run this JamBank migration in the BillPaymentPartners database.', 16, 1);
    RETURN;
END;
GO

-- 004: 3NF / integrity upgrade for the JamBank tables. Idempotent: safe to re-run.
-- Adds: users table, the bank's own FLOW/SAGICOR biller accounts (third ledger),
-- the debited-account link on bank transactions, and foreign keys.
-- Existing customer data is preserved.

-- 1. Users (replaces the hard-coded logon). The password hash is written by the
--    application at start-up (PBKDF2); 'PENDING' marks a hash not yet set.
IF OBJECT_ID(N'dbo.JamBankUsers', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.JamBankUsers
    (
        UserId INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_JamBankUsers PRIMARY KEY,
        Username NVARCHAR(50) NOT NULL CONSTRAINT UQ_JamBankUsers_Username UNIQUE,
        PasswordHash NVARCHAR(200) NOT NULL,
        IsActive BIT NOT NULL CONSTRAINT DF_JamBankUsers_IsActive DEFAULT (1),
        DateCreated DATETIME2(3) NOT NULL CONSTRAINT DF_JamBankUsers_DateCreated DEFAULT (SYSUTCDATETIME())
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.JamBankUsers WHERE UserId = 1)
BEGIN
    SET IDENTITY_INSERT dbo.JamBankUsers ON;
    INSERT INTO dbo.JamBankUsers (UserId, Username, PasswordHash) VALUES (1, N'testuser', N'PENDING');
    SET IDENTITY_INSERT dbo.JamBankUsers OFF;
END;
GO

-- 2. The bank's own accounts for each biller (FLOW / SAGICOR LIFE accounts held with the bank).
--    Also the lookup table for the Biller code (strict 3NF).
IF OBJECT_ID(N'dbo.JamBankBillerAccounts', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.JamBankBillerAccounts
    (
        BillerAccountId INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_JamBankBillerAccounts PRIMARY KEY,
        Biller NVARCHAR(20) NOT NULL CONSTRAINT UQ_JamBankBillerAccounts_Biller UNIQUE,
        AccountNumber NVARCHAR(50) NOT NULL CONSTRAINT UQ_JamBankBillerAccounts_Number UNIQUE,
        AccountName NVARCHAR(100) NOT NULL,
        Balance DECIMAL(18,2) NOT NULL CONSTRAINT DF_JamBankBillerAccounts_Balance DEFAULT (0),
        CONSTRAINT CK_JamBankBillerAccounts_Balance CHECK (Balance >= 0)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.JamBankBillerAccounts WHERE Biller = N'FLOW')
    INSERT INTO dbo.JamBankBillerAccounts (Biller, AccountNumber, AccountName, Balance)
    VALUES (N'FLOW', N'JB-FLOW-0001', N'FLOW collections account at JamBank', 0);
GO

IF NOT EXISTS (SELECT 1 FROM dbo.JamBankBillerAccounts WHERE Biller = N'SAGICOR')
    INSERT INTO dbo.JamBankBillerAccounts (Biller, AccountNumber, AccountName, Balance)
    VALUES (N'SAGICOR', N'JB-SAGICOR-0001', N'SAGICOR LIFE collections account at JamBank', 0);
GO

-- 3. Which customer account was debited.
IF COL_LENGTH(N'dbo.JamBankTransactions', N'JamBankAccountId') IS NULL
    ALTER TABLE dbo.JamBankTransactions ADD JamBankAccountId INT NULL;
GO

-- Back-fill rows created before this column existed, where the account can be identified.
UPDATE t
SET t.JamBankAccountId = (SELECT TOP (1) a.JamBankAccountId FROM dbo.JamBankAccounts a WHERE a.UserId = t.UserId ORDER BY a.JamBankAccountId)
FROM dbo.JamBankTransactions t
WHERE t.JamBankAccountId IS NULL;
GO

-- 4. Ledger of credits to the bank's biller accounts (one row per completed payment).
IF OBJECT_ID(N'dbo.JamBankBillerTransactions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.JamBankBillerTransactions
    (
        BillerTransactionId BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_JamBankBillerTransactions PRIMARY KEY,
        BillerAccountId INT NOT NULL,
        JamBankTransactionId BIGINT NOT NULL,
        TxnDate DATETIME NOT NULL,
        Narrative NVARCHAR(500) NOT NULL,
        Amount DECIMAL(18,2) NOT NULL,
        NewBalance DECIMAL(18,2) NOT NULL,
        CONSTRAINT UQ_JamBankBillerTransactions_Txn UNIQUE (JamBankTransactionId),
        CONSTRAINT CK_JamBankBillerTransactions_Amount CHECK (Amount > 0)
    );
END;
GO

-- 5. Allowed transaction statuses.
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_JamBankTransactions_Status')
    ALTER TABLE dbo.JamBankTransactions
        ADD CONSTRAINT CK_JamBankTransactions_Status CHECK (Status IN (N'Pending', N'Completed', N'Failed'));
GO

-- 6. Foreign keys.
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_JamBankAccounts_Users')
    ALTER TABLE dbo.JamBankAccounts ADD CONSTRAINT FK_JamBankAccounts_Users
        FOREIGN KEY (UserId) REFERENCES dbo.JamBankUsers (UserId);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_JamBankLinkedAccounts_Users')
    ALTER TABLE dbo.JamBankLinkedAccounts ADD CONSTRAINT FK_JamBankLinkedAccounts_Users
        FOREIGN KEY (UserId) REFERENCES dbo.JamBankUsers (UserId);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_JamBankLinkedAccounts_Biller')
    ALTER TABLE dbo.JamBankLinkedAccounts ADD CONSTRAINT FK_JamBankLinkedAccounts_Biller
        FOREIGN KEY (Biller) REFERENCES dbo.JamBankBillerAccounts (Biller);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_JamBankTransactions_Users')
    ALTER TABLE dbo.JamBankTransactions ADD CONSTRAINT FK_JamBankTransactions_Users
        FOREIGN KEY (UserId) REFERENCES dbo.JamBankUsers (UserId);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_JamBankTransactions_Account')
    ALTER TABLE dbo.JamBankTransactions ADD CONSTRAINT FK_JamBankTransactions_Account
        FOREIGN KEY (JamBankAccountId) REFERENCES dbo.JamBankAccounts (JamBankAccountId);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_JamBankBillerTransactions_Account')
    ALTER TABLE dbo.JamBankBillerTransactions ADD CONSTRAINT FK_JamBankBillerTransactions_Account
        FOREIGN KEY (BillerAccountId) REFERENCES dbo.JamBankBillerAccounts (BillerAccountId);
GO
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_JamBankBillerTransactions_Txn')
    ALTER TABLE dbo.JamBankBillerTransactions ADD CONSTRAINT FK_JamBankBillerTransactions_Txn
        FOREIGN KEY (JamBankTransactionId) REFERENCES dbo.JamBankTransactions (JamBankTransactionId);
GO

-- 7. Indexes: a payment reference is recorded once per bank; history lookups.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_JamBankTransactions_ExternalReference')
    CREATE UNIQUE INDEX UX_JamBankTransactions_ExternalReference
        ON dbo.JamBankTransactions (ExternalReference) WHERE ExternalReference IS NOT NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_JamBankTransactions_User_Date')
    CREATE INDEX IX_JamBankTransactions_User_Date ON dbo.JamBankTransactions (UserId, TxnDate DESC);
GO
