
-- 005_reset_demo_data.sql
-- DEMO USE ONLY. Returns the database to its seeded starting state so the
-- payment flow can be demonstrated repeatedly:
--   * deletes all bank and partner transactions
--   * deletes linked biller accounts (remove that DELETE to keep links)
--   * restores seeded bank and partner balances
-- Does not drop tables or change accounts, users or billers.

USE BillPaymentPartners;
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;

DELETE FROM dbo.PartnerTransactions;
DELETE FROM dbo.JamBankTransactions;
DELETE FROM dbo.JamBankLinkedAccounts;

UPDATE dbo.JamBankAccounts SET Balance = 25000.00
WHERE UserId = 1 AND AccountNumber = N'123456789';
UPDATE dbo.JamBankAccounts SET Balance = 4300.50
WHERE UserId = 1 AND AccountNumber = N'987654321';

UPDATE a SET a.CurrentBalance = v.Balance
FROM dbo.PartnerAccounts AS a
JOIN (VALUES
    ('FLOW',    N'FLOW100001', CAST(5000.00  AS DECIMAL(18,2))),
    ('FLOW',    N'FLOW100002', CAST(8500.00  AS DECIMAL(18,2))),
    ('FLOW',    N'FLOW100003', CAST(1200.00  AS DECIMAL(18,2))),
    ('SAGICOR', N'SAG100001',  CAST(15000.00 AS DECIMAL(18,2))),
    ('SAGICOR', N'SAG100002',  CAST(7500.00  AS DECIMAL(18,2))),
    ('SAGICOR', N'SAG100003',  CAST(3000.00  AS DECIMAL(18,2)))
) AS v (Provider, AccountNumber, Balance)
  ON a.Provider = v.Provider AND a.AccountNumber = v.AccountNumber;

COMMIT TRANSACTION;
GO

SELECT AccountNumber, Balance FROM dbo.JamBankAccounts;
SELECT Provider, AccountNumber, CurrentBalance FROM dbo.PartnerAccounts;
GO
