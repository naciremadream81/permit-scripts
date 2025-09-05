#!/bin/bash

# Building Permit Management System Installation Script (PostgreSQL Version)
# For macOS and Linux systems

echo "🚀 Starting Building Permit Management System installation with PostgreSQL..."

# Check if Node.js is installed
if ! command -v node &> /dev/null; then
    echo "Node.js not found. Installing Node.js..."
    
    # For macOS
    if [[ "$OSTYPE" == "darwin"* ]]; then
        brew install node
    # For Linux (Ubuntu/Debian)
    elif [[ -f /etc/lsb-release ]]; then
        curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
        sudo apt-get install -y nodejs
    # For other Linux distros
    else
        echo "Please install Node.js manually from https://nodejs.org/"
        exit 1
    fi
fi

# Check if Git is installed
if ! command -v git &> /dev/null; then
    echo "Git not found. Installing Git..."
    
    # For macOS
    if [[ "$OSTYPE" == "darwin"* ]]; then
        brew install git
    # For Linux (Ubuntu/Debian)
    elif [[ -f /etc/lsb-release ]]; then
        sudo apt-get install -y git
    # For other Linux distros
    else
        echo "Please install Git manually from https://git-scm.com/"
        exit 1
    fi
fi

# Check if PostgreSQL is installed
if ! command -v psql &> /dev/null; then
    echo "PostgreSQL not found. Installing PostgreSQL..."
    
    # For macOS
    if [[ "$OSTYPE" == "darwin"* ]]; then
        brew install postgresql
        brew services start postgresql
    # For Linux (Ubuntu/Debian)
    elif [[ -f /etc/lsb-release ]]; then
        sudo apt-get install -y postgresql postgresql-contrib
        sudo service postgresql start
    # For other Linux distros
    else
        echo "Please install PostgreSQL manually from https://www.postgresql.org/"
        exit 1
    fi
fi

# Create project directory
PROJECT_DIR="building-permit-system-pg"
if [ -d "$PROJECT_DIR" ]; then
    echo "Project directory already exists. Updating instead..."
    cd "$PROJECT_DIR"
else
    echo "Creating project directory..."
    mkdir "$PROJECT_DIR" && cd "$PROJECT_DIR"
fi

# Initialize Git repository
git init

# Create directory structure
echo "📁 Creating directory structure..."
mkdir -p \
    client/src/{api,components,features,hooks,models,pages,store,utils} \
    server/{config,controllers,middlewares,models,routes,services} \
    database/migrations \
    scripts \
    docs

# Create frontend (React) files
echo "🖥️  Setting up React frontend..."

# Initialize React app with TypeScript
npx create-react-app client --template typescript
cd client

# Install frontend dependencies
echo "📦 Installing frontend dependencies..."
npm install --save \
    react-router-dom \
    @reduxjs/toolkit react-redux \
    formik yup \
    pdf-lib \
    axios \
    @types/react-router-dom \
    @types/node

# Create frontend files (same as before)
cat > src/App.tsx << 'EOL'
// src/App.tsx
import React, { useEffect } from 'react';
import { BrowserRouter as Router, Routes, Route } from 'react-router-dom';
import { Provider } from 'react-redux';
import store from './store';
import { fetchPermitPackages, fetchCustomers, fetchContractors } from './api/permitService';
import { setLoading, setError } from './store/permitSlice';
import DashboardPage from './pages/DashboardPage';
import PermitPackagePage from './pages/PermitPackagePage';
import CustomerPage from './pages/CustomerPage';
import ContractorPage from './pages/ContractorPage';
import TemplatePage from './pages/TemplatePage';
import NavBar from './components/NavBar';
import LoginPage from './pages/LoginPage';
import './App.css';

const App: React.FC = () => {
  useEffect(() => {
    const loadInitialData = async () => {
      try {
        store.dispatch(setLoading(true));
        const [packages, customers, contractors] = await Promise.all([
          fetchPermitPackages(),
          fetchCustomers(),
          fetchContractors()
        ]);
        // Dispatch actions to store the data
        store.dispatch(setLoading(false));
      } catch (error) {
        store.dispatch(setError(error instanceof Error ? error.message : 'Unknown error'));
        store.dispatch(setLoading(false));
      }
    };
    
    loadInitialData();
  }, []);

  return (
    <Provider store={store}>
      <Router>
        <div className="app-container">
          <NavBar />
          <div className="content-container">
            <Routes>
              <Route path="/" element={<DashboardPage />} />
              <Route path="/permits/:id" element={<PermitPackagePage />} />
              <Route path="/customers" element={<CustomerPage />} />
              <Route path="/contractors" element={<ContractorPage />} />
              <Route path="/templates" element={<TemplatePage />} />
              <Route path="/login" element={<LoginPage />} />
            </Routes>
          </div>
        </div>
      </Router>
    </Provider>
  );
};

export default App;
EOL

cd ..

# Set up backend (Express.js with PostgreSQL)
echo "🔙 Setting up Express.js backend with PostgreSQL..."
cd server
npm init -y
npm install --save \
    express \
    body-parser \
    multer \
    cors \
    helmet \
    morgan \
    pg pg-hstore \
    sequelize \
    sequelize-cli \
    dotenv

# Initialize Sequelize
npx sequelize-cli init

# Create environment file
cat > .env << 'EOL'
DB_NAME=permit_system
DB_USER=postgres
DB_PASSWORD=postgres
DB_HOST=localhost
DB_PORT=5432
JWT_SECRET=your_jwt_secret_here
UPLOAD_DIR=./uploads
EOL

# Update Sequelize config
cat > config/config.json << 'EOL'
{
  "development": {
    "username": "postgres",
    "password": "postgres",
    "database": "permit_system",
    "host": "127.0.0.1",
    "dialect": "postgres",
    "operatorsAliases": false
  },
  "test": {
    "username": "postgres",
    "password": "postgres",
    "database": "permit_system_test",
    "host": "127.0.0.1",
    "dialect": "postgres",
    "operatorsAliases": false
  },
  "production": {
    "username": "postgres",
    "password": "postgres",
    "database": "permit_system_prod",
    "host": "127.0.0.1",
    "dialect": "postgres",
    "operatorsAliases": false
  }
}
EOL

# Create database setup script
cat > scripts/setup-db.sh << 'EOL'
#!/bin/bash

# Create database and user
psql -U postgres -c "CREATE DATABASE permit_system;"
psql -U postgres -c "CREATE DATABASE permit_system_test;"
psql -U postgres -d permit_system -c "CREATE EXTENSION IF NOT EXISTS \"uuid-ossp\";"
psql -U postgres -d permit_system_test -c "CREATE EXTENSION IF NOT EXISTS \"uuid-ossp\";"

echo "PostgreSQL databases created successfully"
EOL

chmod +x scripts/setup-db.sh

# Create server.js with PostgreSQL setup
cat > server.js << 'EOL'
require('dotenv').config();
const express = require('express');
const bodyParser = require('body-parser');
const multer = require('multer');
const path = require('path');
const fs = require('fs');
const { Sequelize, DataTypes } = require('sequelize');

// Initialize Sequelize
const sequelize = new Sequelize(
  process.env.DB_NAME,
  process.env.DB_USER,
  process.env.DB_PASSWORD,
  {
    host: process.env.DB_HOST,
    port: process.env.DB_PORT,
    dialect: 'postgres',
    logging: false
  }
);

// Test the database connection
(async () => {
  try {
    await sequelize.authenticate();
    console.log('Connection to PostgreSQL has been established successfully.');
    await sequelize.sync({ alter: true });
    console.log('All models were synchronized successfully.');
  } catch (error) {
    console.error('Unable to connect to the database:', error);
  }
})();

// Define models
const Customer = sequelize.define('Customer', {
  id: {
    type: DataTypes.UUID,
    defaultValue: Sequelize.UUIDV4,
    primaryKey: true
  },
  name: {
    type: DataTypes.STRING,
    allowNull: false
  },
  email: {
    type: DataTypes.STRING,
    allowNull: false,
    unique: true,
    validate: {
      isEmail: true
    }
  },
  phone: {
    type: DataTypes.STRING,
    allowNull: false
  },
  company: DataTypes.STRING,
  licenseNumber: DataTypes.STRING,
  billingAddress: DataTypes.JSONB,
  projectAddress: {
    type: DataTypes.JSONB,
    allowNull: false
  },
  notes: DataTypes.TEXT
});

const Contractor = sequelize.define('Contractor', {
  id: {
    type: DataTypes.UUID,
    defaultValue: Sequelize.UUIDV4,
    primaryKey: true
  },
  name: {
    type: DataTypes.STRING,
    allowNull: false
  },
  email: {
    type: DataTypes.STRING,
    allowNull: false,
    unique: true,
    validate: {
      isEmail: true
    }
  },
  phone: {
    type: DataTypes.STRING,
    allowNull: false
  },
  company: DataTypes.STRING,
  licenseNumber: DataTypes.STRING,
  specialty: {
    type: DataTypes.STRING,
    allowNull: false
  },
  licenseExpiration: DataTypes.DATE,
  insuranceInfo: DataTypes.TEXT
});

const PermitPackage = sequelize.define('PermitPackage', {
  id: {
    type: DataTypes.UUID,
    defaultValue: Sequelize.UUIDV4,
    primaryKey: true
  },
  permitNumber: DataTypes.STRING,
  description: {
    type: DataTypes.TEXT,
    allowNull: false
  },
  status: {
    type: DataTypes.ENUM(
      'Draft',
      'Submitted',
      'Under Review',
      'Approved',
      'Rejected',
      'Issued',
      'Closed'
    ),
    defaultValue: 'Draft',
    allowNull: false
  },
  projectAddress: {
    type: DataTypes.JSONB,
    allowNull: false
  },
  notes: DataTypes.TEXT
});

const Document = sequelize.define('Document', {
  id: {
    type: DataTypes.UUID,
    defaultValue: Sequelize.UUIDV4,
    primaryKey: true
  },
  name: {
    type: DataTypes.STRING,
    allowNull: false
  },
  type: {
    type: DataTypes.ENUM('template', 'attachment', 'filled'),
    allowNull: false
  },
  filePath: {
    type: DataTypes.STRING,
    allowNull: false
  },
  fields: DataTypes.JSONB,
  isSigned: {
    type: DataTypes.BOOLEAN,
    defaultValue: false
  }
});

// Define relationships
Customer.hasMany(PermitPackage, { foreignKey: 'customerId' });
PermitPackage.belongsTo(Customer, { foreignKey: 'customerId' });

PermitPackage.belongsToMany(Contractor, { through: 'PackageContractors' });
Contractor.belongsToMany(PermitPackage, { through: 'PackageContractors' });

PermitPackage.hasMany(Document, { foreignKey: 'packageId' });
Document.belongsTo(PermitPackage, { foreignKey: 'packageId' });

// Set up Express
const app = express();
const upload = multer({ dest: process.env.UPLOAD_DIR || './uploads' });

app.use(bodyParser.json());
app.use(express.static('public'));

// API routes would go here...

const PORT = process.env.PORT || 5000;
app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});
EOL

cd ..

# Create start script in root package.json
echo "📜 Creating root package.json..."
cat > package.json << 'EOL'
{
  "name": "building-permit-system-pg",
  "version": "1.0.0",
  "scripts": {
    "start": "concurrently \"npm run server\" \"npm run client\"",
    "server": "cd server && node server.js",
    "client": "cd client && npm start",
    "install-all": "npm install && cd client && npm install && cd ../server && npm install",
    "build": "cd client && npm run build",
    "setup-db": "cd server && ./scripts/setup-db.sh"
  },
  "devDependencies": {
    "concurrently": "^7.0.0"
  }
}
EOL

# Install root dependencies
npm install concurrently

echo "🔧 Finalizing setup..."
# Create README.md
cat > README.md << 'EOL'
# Building Permit Management System (PostgreSQL Version)

## System Overview
This system helps permit coordinators manage building permit applications through their entire lifecycle using PostgreSQL.

## Prerequisites
- PostgreSQL installed and running
- PostgreSQL user 'postgres' with password 'postgres' (or update server/config/config.json)

## Installation
1. Run the installation script
2. Navigate to the project directory
3. Setup database: `npm run setup-db`
4. Install dependencies: `npm run install-all`
5. Start the application: `npm start`

## Accessing the System
- Frontend: http://localhost:3000
- Backend API: http://localhost:5000

## Database Configuration
Update server/config/config.json with your PostgreSQL credentials if needed.
EOL

echo "🎉 Installation complete!"
echo "To start the application:"
echo "1. cd building-permit-system-pg"
echo "2. npm run setup-db (to create databases)"
echo "3. npm run install-all"
echo "4. npm start"
echo ""
echo "Access the application at http://localhost:3000"