DROP DATABASE IF EXISTS OnlineStoreDB;
CREATE DATABASE OnlineStoreDB;
USE OnlineStoreDB;


-- 1) Customers
CREATE TABLE Customers (
    CustomerID INT NOT NULL AUTO_INCREMENT,
    FirstName VARCHAR(50) NOT NULL,
    LastName VARCHAR(50) NOT NULL,
    Email VARCHAR(100) NOT NULL,
    Phone VARCHAR(20) NULL,
    CreatedAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_customers
        PRIMARY KEY (CustomerID),

    CONSTRAINT uq_customers_email
        UNIQUE (Email),

    CONSTRAINT chk_customers_first_name
        CHECK (CHAR_LENGTH(TRIM(FirstName)) > 0),

    CONSTRAINT chk_customers_last_name
        CHECK (CHAR_LENGTH(TRIM(LastName)) > 0),

    CONSTRAINT chk_customers_email
        CHECK (CHAR_LENGTH(TRIM(Email)) > 0)
) ENGINE=InnoDB;


-- 2) CustomerProfiles
CREATE TABLE CustomerProfiles (
    CustomerID INT NOT NULL,
    Address VARCHAR(200) NULL,
    City VARCHAR(50) NULL,
    BirthDate DATE NULL,
    Notes VARCHAR(200) NULL,

    CONSTRAINT pk_customer_profiles
        PRIMARY KEY (CustomerID),

    CONSTRAINT fk_customer_profiles_customer
        FOREIGN KEY (CustomerID)
        REFERENCES Customers (CustomerID)
        ON DELETE CASCADE
        ON UPDATE CASCADE
) ENGINE=InnoDB;


-- 3) Employees
CREATE TABLE Employees (
    EmployeeID INT NOT NULL AUTO_INCREMENT,
    FullName VARCHAR(100) NOT NULL,
    Email VARCHAR(100) NOT NULL,
    Role VARCHAR(30) NOT NULL,
    ManagerID INT NULL,
    HireDate DATE NOT NULL,

    CONSTRAINT pk_employees
        PRIMARY KEY (EmployeeID),

    CONSTRAINT uq_employees_email
        UNIQUE (Email),

    CONSTRAINT chk_employees_full_name
        CHECK (CHAR_LENGTH(TRIM(FullName)) > 0),

    CONSTRAINT chk_employees_email
        CHECK (CHAR_LENGTH(TRIM(Email)) > 0),

    CONSTRAINT chk_employees_role
        CHECK (CHAR_LENGTH(TRIM(Role)) > 0),

    CONSTRAINT fk_employees_manager
        FOREIGN KEY (ManagerID)
        REFERENCES Employees (EmployeeID)
        ON DELETE SET NULL
        ON UPDATE RESTRICT
) ENGINE=InnoDB;



DELIMITER $$

CREATE TRIGGER trg_employees_no_self_manager_ai
AFTER INSERT ON Employees
FOR EACH ROW
BEGIN
    IF NEW.ManagerID IS NOT NULL
       AND NEW.ManagerID = NEW.EmployeeID THEN

        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT =
                'An employee cannot be their own manager';
    END IF;
END$$

CREATE TRIGGER trg_employees_no_self_manager_bu
BEFORE UPDATE ON Employees
FOR EACH ROW
BEGIN
    IF NEW.ManagerID IS NOT NULL
       AND NEW.ManagerID = NEW.EmployeeID THEN

        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT =
                'An employee cannot be their own manager';
    END IF;
END$$

DELIMITER ;


-- Rule: no manager cycles (A manages B and B manages A, or longer loops).
-- Walks up the chain of managers starting from the new manager; if it reaches the employee himself -> rejected.
DELIMITER $$

CREATE TRIGGER trg_employees_no_cycle_bu
BEFORE UPDATE ON Employees
FOR EACH ROW
BEGIN
    DECLARE v_cur   INT;
    DECLARE v_next  INT;
    DECLARE v_depth INT DEFAULT 0;

    IF NEW.ManagerID IS NOT NULL THEN
        SET v_cur = NEW.ManagerID;
        WHILE v_cur IS NOT NULL AND v_depth < 100 DO
            IF v_cur = NEW.EmployeeID THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Manager cycle is not allowed';
            END IF;
            SET v_next = NULL;
            SELECT ManagerID INTO v_next FROM Employees WHERE EmployeeID = v_cur;
            SET v_cur = v_next;
            SET v_depth = v_depth + 1;
        END WHILE;
    END IF;
END$$

DELIMITER ;


-- 4) Categories
CREATE TABLE Categories (
    CategoryID INT NOT NULL AUTO_INCREMENT,
    CategoryName VARCHAR(50) NOT NULL,
    Description VARCHAR(200) NULL,

    CONSTRAINT pk_categories
        PRIMARY KEY (CategoryID),

    CONSTRAINT uq_categories_name
        UNIQUE (CategoryName),

    CONSTRAINT chk_categories_name
        CHECK (CHAR_LENGTH(TRIM(CategoryName)) > 0)
) ENGINE=InnoDB;


-- 5) Products
CREATE TABLE Products (
    ProductID INT NOT NULL AUTO_INCREMENT,
    CategoryID INT NOT NULL,
    ProductName VARCHAR(100) NOT NULL,
    UnitPrice DECIMAL(12,2) NOT NULL,
    StockQty INT NOT NULL DEFAULT 0,
    IsActive TINYINT(1) NOT NULL DEFAULT 1,

    CONSTRAINT pk_products
        PRIMARY KEY (ProductID),

    CONSTRAINT chk_products_name
        CHECK (CHAR_LENGTH(TRIM(ProductName)) > 0),

    CONSTRAINT chk_products_price
        CHECK (UnitPrice > 0),

    CONSTRAINT chk_products_stock
        CHECK (StockQty >= 0),

    CONSTRAINT chk_products_active
        CHECK (IsActive IN (0, 1)),

    CONSTRAINT fk_products_category
        FOREIGN KEY (CategoryID)
        REFERENCES Categories (CategoryID)
        ON DELETE RESTRICT
        ON UPDATE CASCADE
) ENGINE=InnoDB;
-- 6) Orders
CREATE TABLE Orders (
    OrderID INT NOT NULL AUTO_INCREMENT,
    CustomerID INT NOT NULL,
    EmployeeID INT NULL,
    OrderDate DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    OrderStatus VARCHAR(20) NOT NULL DEFAULT 'Pending',
    -- shipping data copied from CustomerProfiles at order time (snapshot)
    ShippingAddress VARCHAR(200) NOT NULL,
    ShippingCity VARCHAR(50) NOT NULL,

    CONSTRAINT pk_orders
        PRIMARY KEY (OrderID),

    CONSTRAINT fk_orders_customer
        FOREIGN KEY (CustomerID)
        REFERENCES Customers(CustomerID)
        ON DELETE RESTRICT
        ON UPDATE CASCADE,

    CONSTRAINT fk_orders_employee
        FOREIGN KEY (EmployeeID)
        REFERENCES Employees(EmployeeID)
        ON DELETE SET NULL
        ON UPDATE CASCADE,

    CONSTRAINT chk_orders_status
        CHECK (OrderStatus IN (
            'Pending', 'Confirmed', 'Processing',
            'Shipped', 'Delivered', 'Cancelled'
        ))
) ENGINE=InnoDB;


-- Allowed order status transitions:
--   Pending -> Confirmed | Cancelled
--   Confirmed -> Processing | Shipped | Cancelled
--   Processing -> Shipped | Cancelled
--   Shipped -> Delivered
--   Delivered, Cancelled -> final (no change)
DELIMITER $$

CREATE TRIGGER trg_orders_status_transition_bu
BEFORE UPDATE ON Orders
FOR EACH ROW
BEGIN
    IF NEW.OrderStatus <> OLD.OrderStatus AND NOT (
          (OLD.OrderStatus = 'Pending'    AND NEW.OrderStatus IN ('Confirmed', 'Cancelled'))
       OR (OLD.OrderStatus = 'Confirmed'  AND NEW.OrderStatus IN ('Processing', 'Shipped', 'Cancelled'))
       OR (OLD.OrderStatus = 'Processing' AND NEW.OrderStatus IN ('Shipped', 'Cancelled'))
       OR (OLD.OrderStatus = 'Shipped'    AND NEW.OrderStatus = 'Delivered')
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid order status transition';
    END IF;
END$$

DELIMITER ;


-- 7) OrderItems
CREATE TABLE OrderItems (
    OrderID INT NOT NULL,
    ProductID INT NOT NULL,
    Quantity INT NOT NULL,
    UnitPrice DECIMAL(12,2) NOT NULL,

    CONSTRAINT pk_order_items
        PRIMARY KEY (OrderID, ProductID),

    CONSTRAINT fk_order_items_order
        FOREIGN KEY (OrderID)
        REFERENCES Orders(OrderID)
        ON DELETE CASCADE
        ON UPDATE CASCADE,

    CONSTRAINT fk_order_items_product
        FOREIGN KEY (ProductID)
        REFERENCES Products(ProductID)
        ON DELETE RESTRICT
        ON UPDATE CASCADE,

    CONSTRAINT chk_order_items_quantity
        CHECK (Quantity > 0),

    CONSTRAINT chk_order_items_price
        CHECK (UnitPrice > 0)
) ENGINE=InnoDB;


-- 8) Payments
CREATE TABLE Payments (
    PaymentID INT NOT NULL AUTO_INCREMENT,
    OrderID INT NOT NULL,
    PaymentDate DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    Amount DECIMAL(12,2) NOT NULL,
    PaymentMethod VARCHAR(30) NOT NULL,
    PaymentStatus VARCHAR(20) NOT NULL DEFAULT 'Pending',

    CONSTRAINT pk_payments
        PRIMARY KEY (PaymentID),

    CONSTRAINT fk_payments_order
        FOREIGN KEY (OrderID)
        REFERENCES Orders(OrderID)
        ON DELETE RESTRICT
        ON UPDATE CASCADE,

    CONSTRAINT chk_payments_amount
        CHECK (Amount > 0),

    CONSTRAINT chk_payments_method
        CHECK (PaymentMethod IN (
            'Cash', 'Credit Card', 'Debit Card', 'Wallet'
        )),

    CONSTRAINT chk_payments_status
        CHECK (PaymentStatus IN (
            'Pending', 'Paid', 'Failed',
            'Cancelled', 'Refunded'
        ))
) ENGINE=InnoDB;



-- Cross-table rules for successful payments:
--   1) an order can have only one 'Paid' payment
--   2) a 'Paid' payment must equal the order total (SUM of Quantity * UnitPrice)
DELIMITER $$

CREATE TRIGGER trg_payments_paid_rules_bi
BEFORE INSERT ON Payments
FOR EACH ROW
BEGIN
    DECLARE v_total DECIMAL(12,2);

    IF NEW.PaymentStatus = 'Paid' THEN
        IF EXISTS (SELECT 1 FROM Payments
                   WHERE OrderID = NEW.OrderID AND PaymentStatus = 'Paid') THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'This order already has a successful payment';
        END IF;

        SELECT SUM(Quantity * UnitPrice) INTO v_total
        FROM OrderItems WHERE OrderID = NEW.OrderID;

        IF v_total IS NULL OR NEW.Amount <> v_total THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'A Paid payment must equal the order total';
        END IF;
    END IF;
END$$

CREATE TRIGGER trg_payments_paid_rules_bu
BEFORE UPDATE ON Payments
FOR EACH ROW
BEGIN
    DECLARE v_total DECIMAL(12,2);

    IF NEW.PaymentStatus = 'Paid' THEN
        IF EXISTS (SELECT 1 FROM Payments
                   WHERE OrderID = NEW.OrderID AND PaymentStatus = 'Paid'
                     AND PaymentID <> NEW.PaymentID) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'This order already has a successful payment';
        END IF;

        SELECT SUM(Quantity * UnitPrice) INTO v_total
        FROM OrderItems WHERE OrderID = NEW.OrderID;

        IF v_total IS NULL OR NEW.Amount <> v_total THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'A Paid payment must equal the order total';
        END IF;
    END IF;
END$$

DELIMITER ;


-- Allowed payment status transitions:
--   Pending -> Paid | Failed | Cancelled
--   Paid -> Refunded
--   Failed, Cancelled, Refunded -> final (no change)
DELIMITER $$

CREATE TRIGGER trg_payments_status_transition_bu
BEFORE UPDATE ON Payments
FOR EACH ROW
BEGIN
    IF NEW.PaymentStatus <> OLD.PaymentStatus AND NOT (
          (OLD.PaymentStatus = 'Pending' AND NEW.PaymentStatus IN ('Paid', 'Failed', 'Cancelled'))
       OR (OLD.PaymentStatus = 'Paid'    AND NEW.PaymentStatus = 'Refunded')
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid payment status transition';
    END IF;
END$$

DELIMITER ;


-- 9) Shipments
CREATE TABLE Shipments (
    ShipmentID INT NOT NULL AUTO_INCREMENT,
    OrderID INT NOT NULL,
    TrackingNumber VARCHAR(100) NULL,
    Carrier VARCHAR(50) NULL,
    ShipmentDate DATETIME NULL,
    DeliveredAt DATETIME NULL,
    ShipmentStatus VARCHAR(20) NOT NULL DEFAULT 'Pending',

    CONSTRAINT pk_shipments
        PRIMARY KEY (ShipmentID),

    CONSTRAINT uq_shipments_order
        UNIQUE (OrderID),

    CONSTRAINT uq_shipments_tracking
        UNIQUE (TrackingNumber),

    CONSTRAINT fk_shipments_order
        FOREIGN KEY (OrderID)
        REFERENCES Orders(OrderID)
        ON DELETE RESTRICT
        ON UPDATE CASCADE,

    CONSTRAINT chk_shipments_status
        CHECK (ShipmentStatus IN (
            'Pending', 'Packed', 'Shipped',
            'InTransit', 'Delivered', 'Cancelled'
        )),

    -- delivery cannot happen before shipping
    CONSTRAINT chk_shipments_dates
        CHECK (DeliveredAt IS NULL
               OR (ShipmentDate IS NOT NULL AND DeliveredAt >= ShipmentDate)),

    -- a Delivered shipment must have a delivery date
    CONSTRAINT chk_shipments_delivered
        CHECK (ShipmentStatus <> 'Delivered' OR DeliveredAt IS NOT NULL)
) ENGINE=InnoDB;

-- Allowed shipment status transitions:
--   Pending -> Packed | Cancelled
--   Packed -> Shipped | Cancelled
--   Shipped -> InTransit | Delivered
--   InTransit -> Delivered
--   Delivered, Cancelled -> final (no change)
DELIMITER $$

CREATE TRIGGER trg_shipments_status_transition_bu
BEFORE UPDATE ON Shipments
FOR EACH ROW
BEGIN
    IF NEW.ShipmentStatus <> OLD.ShipmentStatus AND NOT (
          (OLD.ShipmentStatus = 'Pending'   AND NEW.ShipmentStatus IN ('Packed', 'Cancelled'))
       OR (OLD.ShipmentStatus = 'Packed'    AND NEW.ShipmentStatus IN ('Shipped', 'Cancelled'))
       OR (OLD.ShipmentStatus = 'Shipped'   AND NEW.ShipmentStatus IN ('InTransit', 'Delivered'))
       OR (OLD.ShipmentStatus = 'InTransit' AND NEW.ShipmentStatus = 'Delivered')
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid shipment status transition';
    END IF;
END$$

DELIMITER ;


-- 10) Reviews (second M:N between Customers and Products, with its own attributes)
CREATE TABLE Reviews (
    ReviewID INT NOT NULL AUTO_INCREMENT,
    CustomerID INT NOT NULL,
    ProductID INT NOT NULL,
    Rating TINYINT NOT NULL,
    Comment VARCHAR(500) NULL,
    ReviewDate DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_reviews
        PRIMARY KEY (ReviewID),

    -- one review per customer per product
    CONSTRAINT uq_reviews_customer_product
        UNIQUE (CustomerID, ProductID),

    CONSTRAINT fk_reviews_customer
        FOREIGN KEY (CustomerID)
        REFERENCES Customers (CustomerID)
        ON DELETE CASCADE
        ON UPDATE CASCADE,

    CONSTRAINT fk_reviews_product
        FOREIGN KEY (ProductID)
        REFERENCES Products (ProductID)
        ON DELETE CASCADE
        ON UPDATE CASCADE,

    CONSTRAINT chk_reviews_rating
        CHECK (Rating BETWEEN 1 AND 5),

    CONSTRAINT chk_reviews_comment
        CHECK (Comment IS NULL OR CHAR_LENGTH(TRIM(Comment)) > 0)
) ENGINE=InnoDB;


-- Cross-table rule: a customer can review only a product from one of their Delivered orders
DELIMITER $$

CREATE TRIGGER trg_reviews_verified_purchase_bi
BEFORE INSERT ON Reviews
FOR EACH ROW
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM Orders o
        JOIN OrderItems oi ON oi.OrderID = o.OrderID
        WHERE o.CustomerID = NEW.CustomerID
          AND oi.ProductID = NEW.ProductID
          AND o.OrderStatus = 'Delivered'
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT =
                'A customer can only review a product from a delivered order';
    END IF;
END$$

DELIMITER ;

-- Inspect the created schema.
SHOW TABLES;

SHOW CREATE TABLE Customers;
SHOW CREATE TABLE CustomerProfiles;
SHOW CREATE TABLE Employees;
SHOW CREATE TABLE Categories;
SHOW CREATE TABLE Products;
SHOW CREATE TABLE Orders;
SHOW CREATE TABLE OrderItems;
SHOW CREATE TABLE Payments;
SHOW CREATE TABLE Shipments;
SHOW CREATE TABLE Reviews;

SHOW TRIGGERS;