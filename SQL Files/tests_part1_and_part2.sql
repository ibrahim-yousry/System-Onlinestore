-- ============================================================
-- Tests: Part 1 + Part 2 (ON DELETE / ON UPDATE behaviour + rule violations)
-- Part 1 tables: Customers, CustomerProfiles, Employees, Categories, Products
-- Part 2 tables: Orders, OrderItems, Payments, Shipments, Reviews
-- Run AFTER online_store_Schema.sql. The data script is NOT required:
-- every group builds its own test rows with IDs >= 9000.
--
-- Labels: P1-A..P1-D = Part 1 groups, P2-A..P2-F = Part 2 groups.
-- Every group runs inside a transaction that ends with ROLLBACK,
-- so the database stays unchanged.
-- Statements marked "EXPECTED ERROR" must be rejected (take a screenshot).
--
-- IMPORTANT: run with "Continue on SQL Script Errors" enabled in Workbench
-- (Query menu), or in the terminal:  mysql --force < tests.sql
-- Otherwise the script stops at the first expected error and leaves
-- a transaction open.
-- ============================================================
USE OnlineStoreDB;
ROLLBACK;  -- close any transaction left open by a previous run

-- ############################################################
-- PART 1 TESTS
-- ############################################################

-- ---------- P1-A) Customers -> CustomerProfiles (1:1, CASCADE / CASCADE) ----------
START TRANSACTION;
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9001, 'Test', 'User', 'test9001@mail.com');
INSERT INTO CustomerProfiles (CustomerID, City) VALUES (9001, 'Cairo');
SELECT 'P1-A0 before' AS step, c.CustomerID, p.City FROM Customers c JOIN CustomerProfiles p USING (CustomerID) WHERE c.CustomerID = 9001;

-- ON UPDATE CASCADE: the profile follows the new key
UPDATE Customers SET CustomerID = 9002 WHERE CustomerID = 9001;
SELECT 'P1-A1 after key update' AS step, CustomerID, City FROM CustomerProfiles WHERE CustomerID IN (9001, 9002);

-- ON DELETE CASCADE: deleting the customer deletes the profile
DELETE FROM Customers WHERE CustomerID = 9002;
SELECT 'P1-A2 after delete (expect 0 rows)' AS step, COUNT(*) AS ProfileRows FROM CustomerProfiles WHERE CustomerID IN (9001, 9002);
ROLLBACK;

-- ---------- P1-B) Employees self-reference (SET NULL / RESTRICT) ----------
START TRANSACTION;
INSERT INTO Employees (EmployeeID, FullName, Email, Role, ManagerID, HireDate) VALUES (9101, 'Boss Test', 'boss9101@shop.com', 'Manager', NULL, '2024-01-01');
INSERT INTO Employees (EmployeeID, FullName, Email, Role, ManagerID, HireDate) VALUES (9102, 'Staff Test', 'staff9102@shop.com', 'Sales', 9101, '2024-02-01');

-- EXPECTED ERROR 1451 (ON UPDATE RESTRICT): cannot change a key that is referenced
UPDATE Employees SET EmployeeID = 9199 WHERE EmployeeID = 9101;

-- EXPECTED ERROR (trigger trg_employees_no_cycle_bu): manager cycle 9101 -> 9102 -> 9101
UPDATE Employees SET ManagerID = 9102 WHERE EmployeeID = 9101;

-- ON DELETE SET NULL: staff stays, ManagerID becomes NULL
SELECT 'P1-B1 before' AS step, EmployeeID, ManagerID FROM Employees WHERE EmployeeID IN (9101, 9102);
DELETE FROM Employees WHERE EmployeeID = 9101;
SELECT 'P1-B2 after delete boss' AS step, EmployeeID, ManagerID FROM Employees WHERE EmployeeID = 9102;
ROLLBACK;

-- ---------- P1-C) Categories -> Products (RESTRICT / CASCADE) ----------
START TRANSACTION;
INSERT INTO Categories (CategoryID, CategoryName) VALUES (9201, 'Test Category');
INSERT INTO Products (ProductID, CategoryID, ProductName, UnitPrice, StockQty) VALUES (9301, 9201, 'Test Product', 10.00, 5);

-- EXPECTED ERROR 1451 (ON DELETE RESTRICT): category still has products
DELETE FROM Categories WHERE CategoryID = 9201;

-- ON UPDATE CASCADE: product follows the new category key
UPDATE Categories SET CategoryID = 9202 WHERE CategoryID = 9201;
SELECT 'P1-C1 after category key update' AS step, ProductID, CategoryID FROM Products WHERE ProductID = 9301;
ROLLBACK;

-- ---------- P1-D) Rule violations (each must be rejected) ----------
START TRANSACTION;
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9401, 'A', 'B', 'dup@mail.com');

-- P1-D1 EXPECTED ERROR 1062: duplicate email (UNIQUE)
INSERT INTO Customers (FirstName, LastName, Email) VALUES ('C', 'D', 'dup@mail.com');

-- P1-D2 EXPECTED ERROR 3819: blank first name (CHECK)
INSERT INTO Customers (FirstName, LastName, Email) VALUES ('   ', 'D', 'blank@mail.com');

-- P1-D3 EXPECTED ERROR 1452: profile for a customer that does not exist (FK)
INSERT INTO CustomerProfiles (CustomerID, City) VALUES (999999, 'Giza');

-- P1-D4 second profile for the same customer (PK = 1:1): the first succeeds, the second is rejected with 1062
INSERT INTO CustomerProfiles (CustomerID, City) VALUES (9401, 'Giza');
INSERT INTO CustomerProfiles (CustomerID, City) VALUES (9401, 'Alex');

INSERT INTO Categories (CategoryID, CategoryName) VALUES (9501, 'Violation Category');
-- P1-D5 EXPECTED ERROR 1062: duplicate category name (UNIQUE)
INSERT INTO Categories (CategoryName) VALUES ('Violation Category');
-- P1-D6 EXPECTED ERROR 3819: price must be > 0 (CHECK)
INSERT INTO Products (CategoryID, ProductName, UnitPrice) VALUES (9501, 'Bad Price', -5);
-- P1-D7 EXPECTED ERROR 3819: stock cannot be negative (CHECK)
INSERT INTO Products (CategoryID, ProductName, UnitPrice, StockQty) VALUES (9501, 'Bad Stock', 5, -1);
-- P1-D8 EXPECTED ERROR 3819: IsActive must be 0 or 1 (CHECK)
INSERT INTO Products (CategoryID, ProductName, UnitPrice, IsActive) VALUES (9501, 'Bad Flag', 5, 7);
-- P1-D9 EXPECTED ERROR 1452: product with a category that does not exist (FK)
INSERT INTO Products (CategoryID, ProductName, UnitPrice) VALUES (999999, 'Orphan', 5);

INSERT INTO Employees (EmployeeID, FullName, Email, Role, HireDate) VALUES (9601, 'Self Boss', 'self9601@shop.com', 'Sales', '2024-01-01');
-- P1-D10 EXPECTED ERROR 1644 (trigger): employee cannot be their own manager (update)
UPDATE Employees SET ManagerID = 9601 WHERE EmployeeID = 9601;
-- P1-D11 EXPECTED ERROR 1644 (trigger): employee cannot be their own manager (insert)
INSERT INTO Employees (EmployeeID, FullName, Email, Role, ManagerID, HireDate) VALUES (9602, 'Self Boss 2', 'self9602@shop.com', 'Sales', 9602, '2024-01-01');
-- P1-D12 EXPECTED ERROR 1062: duplicate employee email (UNIQUE)
INSERT INTO Employees (FullName, Email, Role, HireDate) VALUES ('Dup Email', 'self9601@shop.com', 'Sales', '2024-01-01');
ROLLBACK;

-- ############################################################
-- PART 2 TESTS
-- ############################################################

-- ---------- P2-A) Customers -> Orders (RESTRICT / CASCADE) ----------
START TRANSACTION;
INSERT INTO Categories (CategoryID, CategoryName) VALUES (9201, 'T2 Category');
INSERT INTO Products (ProductID, CategoryID, ProductName, UnitPrice, StockQty) VALUES (9301, 9201, 'T2 Product', 100.00, 10);
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9001, 'T2', 'Customer', 't2.customer@mail.com');
INSERT INTO CustomerProfiles (CustomerID, Address, City) VALUES (9001, '1 Test Street', 'Cairo');
INSERT INTO Employees (EmployeeID, FullName, Email, Role, HireDate) VALUES (9101, 'T2 Employee', 't2.emp@shop.com', 'Sales Rep', '2024-01-01');
INSERT INTO Orders (OrderID, CustomerID, EmployeeID, OrderStatus, ShippingAddress, ShippingCity) VALUES (9501, 9001, 9101, 'Pending', '1 Test Street', 'Cairo');
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9301, 2, 100.00);
SELECT 'P2-A0 before' AS step, OrderID, CustomerID FROM Orders WHERE OrderID = 9501;

-- EXPECTED ERROR 1451 (ON DELETE RESTRICT): customer still has orders
DELETE FROM Customers WHERE CustomerID = 9001;

-- ON UPDATE CASCADE: the order follows the new customer key
UPDATE Customers SET CustomerID = 9002 WHERE CustomerID = 9001;
SELECT 'P2-A1 after customer key update' AS step, OrderID, CustomerID FROM Orders WHERE OrderID = 9501;
ROLLBACK;

-- ---------- P2-B) Employees -> Orders (SET NULL / CASCADE) ----------
START TRANSACTION;
INSERT INTO Categories (CategoryID, CategoryName) VALUES (9201, 'T2 Category');
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9001, 'T2', 'Customer', 't2.customer@mail.com');
INSERT INTO Employees (EmployeeID, FullName, Email, Role, HireDate) VALUES (9101, 'T2 Employee', 't2.emp@shop.com', 'Sales Rep', '2024-01-01');
INSERT INTO Orders (OrderID, CustomerID, EmployeeID, OrderStatus, ShippingAddress, ShippingCity) VALUES (9501, 9001, 9101, 'Pending', '1 Test Street', 'Cairo');
SELECT 'P2-B0 before' AS step, OrderID, EmployeeID FROM Orders WHERE OrderID = 9501;

-- ON UPDATE CASCADE: the order follows the new employee key
UPDATE Employees SET EmployeeID = 9102 WHERE EmployeeID = 9101;
SELECT 'P2-B1 after employee key update' AS step, OrderID, EmployeeID FROM Orders WHERE OrderID = 9501;

-- ON DELETE SET NULL: the order stays, EmployeeID becomes NULL
DELETE FROM Employees WHERE EmployeeID = 9102;
SELECT 'P2-B2 after employee delete' AS step, OrderID, EmployeeID FROM Orders WHERE OrderID = 9501;
ROLLBACK;

-- ---------- P2-C) Orders -> OrderItems / Payments / Shipments ----------
START TRANSACTION;
INSERT INTO Categories (CategoryID, CategoryName) VALUES (9201, 'T2 Category');
INSERT INTO Products (ProductID, CategoryID, ProductName, UnitPrice, StockQty) VALUES (9301, 9201, 'T2 Product', 100.00, 10);
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9001, 'T2', 'Customer', 't2.customer@mail.com');
INSERT INTO Orders (OrderID, CustomerID, OrderStatus, ShippingAddress, ShippingCity) VALUES (9501, 9001, 'Pending', '1 Test Street', 'Cairo');
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9301, 2, 100.00);
INSERT INTO Payments (PaymentID, OrderID, Amount, PaymentMethod, PaymentStatus) VALUES (9601, 9501, 200.00, 'Cash', 'Paid');
INSERT INTO Shipments (ShipmentID, OrderID, TrackingNumber, Carrier, ShipmentStatus) VALUES (9701, 9501, 'TRK-T2-9701', 'Bosta', 'Pending');
SELECT 'P2-C0 before' AS step,
       (SELECT COUNT(*) FROM OrderItems WHERE OrderID = 9501) AS Items,
       (SELECT COUNT(*) FROM Payments   WHERE OrderID = 9501) AS Payments,
       (SELECT COUNT(*) FROM Shipments  WHERE OrderID = 9501) AS Shipments;

-- ON UPDATE CASCADE: items, payment and shipment follow the new order key
UPDATE Orders SET OrderID = 9502 WHERE OrderID = 9501;
SELECT 'P2-C1 after order key update' AS step,
       (SELECT COUNT(*) FROM OrderItems WHERE OrderID = 9502) AS Items,
       (SELECT COUNT(*) FROM Payments   WHERE OrderID = 9502) AS Payments,
       (SELECT COUNT(*) FROM Shipments  WHERE OrderID = 9502) AS Shipments;

-- EXPECTED ERROR 1451 (ON DELETE RESTRICT): the order has payments and a shipment
DELETE FROM Orders WHERE OrderID = 9502;

-- After removing the payment and shipment, the order can be deleted
-- and ON DELETE CASCADE removes its items
DELETE FROM Shipments WHERE OrderID = 9502;
DELETE FROM Payments  WHERE OrderID = 9502;
DELETE FROM Orders    WHERE OrderID = 9502;
SELECT 'P2-C2 after order delete (expect 0 rows)' AS step, COUNT(*) AS ItemRows FROM OrderItems WHERE OrderID IN (9501, 9502);
ROLLBACK;

-- ---------- P2-D) Products -> OrderItems (RESTRICT / CASCADE) ----------
START TRANSACTION;
INSERT INTO Categories (CategoryID, CategoryName) VALUES (9201, 'T2 Category');
INSERT INTO Products (ProductID, CategoryID, ProductName, UnitPrice, StockQty) VALUES (9301, 9201, 'T2 Product', 100.00, 10);
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9001, 'T2', 'Customer', 't2.customer@mail.com');
INSERT INTO Orders (OrderID, CustomerID, OrderStatus, ShippingAddress, ShippingCity) VALUES (9501, 9001, 'Pending', '1 Test Street', 'Cairo');
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9301, 2, 100.00);

-- EXPECTED ERROR 1451 (ON DELETE RESTRICT): the product was ordered
DELETE FROM Products WHERE ProductID = 9301;

-- ON UPDATE CASCADE: the order line follows the new product key
UPDATE Products SET ProductID = 9302 WHERE ProductID = 9301;
SELECT 'P2-D1 after product key update' AS step, OrderID, ProductID FROM OrderItems WHERE OrderID = 9501;
ROLLBACK;

-- ---------- P2-E) Reviews (CASCADE on customer and product) ----------
START TRANSACTION;
INSERT INTO Categories (CategoryID, CategoryName) VALUES (9201, 'T2 Category');
INSERT INTO Products (ProductID, CategoryID, ProductName, UnitPrice, StockQty) VALUES (9301, 9201, 'T2 Product', 100.00, 10);
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9001, 'T2', 'Customer', 't2.customer@mail.com');
INSERT INTO CustomerProfiles (CustomerID, Address, City) VALUES (9001, '1 Test Street', 'Cairo');
INSERT INTO Orders (OrderID, CustomerID, OrderStatus, ShippingAddress, ShippingCity) VALUES (9501, 9001, 'Pending', '1 Test Street', 'Cairo');
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9301, 2, 100.00);
-- walk the order through the allowed status transitions
UPDATE Orders SET OrderStatus = 'Confirmed' WHERE OrderID = 9501;
UPDATE Orders SET OrderStatus = 'Shipped'   WHERE OrderID = 9501;
UPDATE Orders SET OrderStatus = 'Delivered' WHERE OrderID = 9501;
INSERT INTO Reviews (ReviewID, CustomerID, ProductID, Rating, Comment) VALUES (9801, 9001, 9301, 5, 'Test review');
SELECT 'P2-E0 before' AS step, ReviewID, CustomerID, ProductID FROM Reviews WHERE ReviewID = 9801;

-- ON UPDATE CASCADE: the review follows the new customer key
UPDATE Customers SET CustomerID = 9002 WHERE CustomerID = 9001;
SELECT 'P2-E1 after customer key update' AS step, ReviewID, CustomerID FROM Reviews WHERE ReviewID = 9801;

-- The customer cannot be deleted while the order exists (RESTRICT),
-- so remove the order first (it has no payment or shipment here)
DELETE FROM Orders WHERE OrderID = 9501;

-- ON DELETE CASCADE: deleting the customer deletes the profile and the review
DELETE FROM Customers WHERE CustomerID = 9002;
SELECT 'P2-E2 after customer delete (expect 0 rows)' AS step,
       (SELECT COUNT(*) FROM Reviews WHERE ReviewID = 9801) AS ReviewRows,
       (SELECT COUNT(*) FROM CustomerProfiles WHERE CustomerID IN (9001, 9002)) AS ProfileRows;
ROLLBACK;

-- ---------- P2-F) Part 2 rule violations (each must be rejected) ----------
START TRANSACTION;
INSERT INTO Categories (CategoryID, CategoryName) VALUES (9201, 'T2 Category');
INSERT INTO Products (ProductID, CategoryID, ProductName, UnitPrice, StockQty) VALUES (9301, 9201, 'T2 Product', 100.00, 10);
INSERT INTO Products (ProductID, CategoryID, ProductName, UnitPrice, StockQty) VALUES (9303, 9201, 'T2 Product B', 50.00, 10);
INSERT INTO Customers (CustomerID, FirstName, LastName, Email) VALUES (9001, 'T2', 'Customer', 't2.customer@mail.com');
INSERT INTO Orders (OrderID, CustomerID, OrderStatus, ShippingAddress, ShippingCity) VALUES (9501, 9001, 'Pending', '1 Test Street', 'Cairo');
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9301, 2, 100.00);
INSERT INTO Payments (PaymentID, OrderID, Amount, PaymentMethod, PaymentStatus) VALUES (9601, 9501, 200.00, 'Cash', 'Paid');
INSERT INTO Shipments (ShipmentID, OrderID, TrackingNumber, Carrier, ShipmentStatus) VALUES (9701, 9501, 'TRK-T2-9701', 'Bosta', 'Pending');

-- P2-F1 EXPECTED ERROR 3819: quantity must be > 0 (CHECK)
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9303, 0, 50.00);
-- P2-F2 EXPECTED ERROR 3819: unit price must be > 0 (CHECK)
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9303, 1, 0);
-- P2-F3 EXPECTED ERROR 1062: same product twice in one order (composite PK)
INSERT INTO OrderItems (OrderID, ProductID, Quantity, UnitPrice) VALUES (9501, 9301, 1, 100.00);
-- P2-F4 EXPECTED ERROR 3819: payment amount must be > 0 (CHECK)
INSERT INTO Payments (OrderID, Amount, PaymentMethod, PaymentStatus) VALUES (9501, 0, 'Cash', 'Pending');
-- P2-F5 EXPECTED ERROR 3819: invalid payment method (CHECK)
INSERT INTO Payments (OrderID, Amount, PaymentMethod, PaymentStatus) VALUES (9501, 10, 'Bitcoin', 'Pending');
-- P2-F6 EXPECTED ERROR 1644 (trigger, multi-table): a second Paid payment for the same order
INSERT INTO Payments (OrderID, Amount, PaymentMethod, PaymentStatus) VALUES (9501, 200.00, 'Cash', 'Paid');
-- P2-F7 EXPECTED ERROR 1644 (trigger): invalid payment transition Paid -> Pending
UPDATE Payments SET PaymentStatus = 'Pending' WHERE PaymentID = 9601;
-- P2-F8 EXPECTED ERROR 1644 (trigger): invalid order transition Pending -> Delivered
UPDATE Orders SET OrderStatus = 'Delivered' WHERE OrderID = 9501;
-- P2-F9 EXPECTED ERROR 1062: a second shipment for the same order (UNIQUE OrderID)
INSERT INTO Shipments (OrderID, TrackingNumber, Carrier, ShipmentStatus) VALUES (9501, 'TRK-T2-9702', 'DHL', 'Pending');
-- P2-F10 EXPECTED ERROR 3819: Delivered shipment without a delivery date (CHECK)
UPDATE Shipments SET ShipmentStatus = 'Delivered' WHERE ShipmentID = 9701;
-- P2-F11 EXPECTED ERROR 3819: delivered before shipped (CHECK)
UPDATE Shipments SET ShipmentDate = '2026-12-02 10:00:00', DeliveredAt = '2026-12-01 10:00:00' WHERE ShipmentID = 9701;
-- P2-F12 EXPECTED ERROR 1364: order without shipping address (NOT NULL, no default)
INSERT INTO Orders (CustomerID, OrderStatus) VALUES (9001, 'Pending');
-- P2-F13 EXPECTED ERROR 1452: order for a customer that does not exist (FK)
INSERT INTO Orders (CustomerID, OrderStatus, ShippingAddress, ShippingCity) VALUES (999999, 'Pending', 'x', 'x');
-- P2-F14 EXPECTED ERROR 1644 (trigger, multi-table): review without a delivered purchase
INSERT INTO Reviews (CustomerID, ProductID, Rating) VALUES (9001, 9301, 5);
ROLLBACK;

-- ---------- Final check: nothing from the tests is left (expect all 0) ----------
SELECT
  (SELECT COUNT(*) FROM Customers  WHERE CustomerID >= 9000) AS CustomersLeft,
  (SELECT COUNT(*) FROM Employees  WHERE EmployeeID >= 9000) AS EmployeesLeft,
  (SELECT COUNT(*) FROM Categories WHERE CategoryID >= 9000) AS CategoriesLeft,
  (SELECT COUNT(*) FROM Products   WHERE ProductID  >= 9000) AS ProductsLeft,
  (SELECT COUNT(*) FROM Orders     WHERE OrderID    >= 9000) AS OrdersLeft,
  (SELECT COUNT(*) FROM Payments   WHERE PaymentID  >= 9000) AS PaymentsLeft,
  (SELECT COUNT(*) FROM Shipments  WHERE ShipmentID >= 9000) AS ShipmentsLeft,
  (SELECT COUNT(*) FROM Reviews    WHERE ReviewID   >= 9000) AS ReviewsLeft;
