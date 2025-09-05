#!/bin/bash

# Permit Pro Scaffolding Script
# This script creates a complete project structure for a React client and a Node.js/Express server.

# Stop the script if any command fails
set -e

# --- Main Project Setup ---
echo "🚀 Starting project setup for Permit Pro..."
PROJECT_NAME="permit-pro"
if [ -d "$PROJECT_NAME" ]; then
  echo "⚠️ Directory '$PROJECT_NAME' already exists. Please remove it or choose a different name."
  exit 1
fi
mkdir $PROJECT_NAME
cd $PROJECT_NAME
echo "✅ Created project directory: $PROJECT_NAME"

# Create a root .gitignore to keep the project clean
echo "Creating root .gitignore..."
cat <<EOF > .gitignore
# Dependencies & Build Artifacts
node_modules/
dist/
.env
.env*.local
npm-debug.log*
yarn-debug.log*
yarn-error.log*

# IDE & Editor Config
.idea/
.vscode/
*.suo
*.ntvs*
*.njsproj
*.sln
*.sw?

# OS Generated Files
.DS_Store
Thumbs.db
EOF

# --- Client (React + Vite) Setup ---
echo " Scaffolding the React client with Vite..."
# Create the React app non-interactively
npm create vite@latest client -- --template react > /dev/null 2>&1
cd client
echo "✅ React client created. Installing dependencies..."
# Install all client-side dependencies
npm install @mui/material @emotion/react @emotion/styled react-router-dom @reduxjs/toolkit react-redux axios react-hook-form > /dev/null 2>&1
echo "✅ Client dependencies installed."

# Create the client's folder structure for better organization
echo "Creating client folder structure..."
mkdir -p src/api src/assets src/components src/features/auth src/features/permits src/hooks src/pages src/store

# Create a placeholder API client file for making requests to the backend
cat <<EOF > src/api/apiClient.js
import axios from 'axios';

// Create an Axios instance with a base URL for the backend API
const apiClient = axios.create({
  baseURL: '/api', // Using a relative URL for proxying in development
});

/**
 * Interceptor to add the JWT token to authorization headers for every request.
 * This ensures that authenticated requests are handled securely.
 */
apiClient.interceptors.request.use((config) => {
  const token = localStorage.getItem('token'); // Assumes token is stored in localStorage
  if (token) {
    config.headers.Authorization = \`Bearer \${token}\`;
  }
  return config;
}, (error) => {
  return Promise.reject(error);
});

export default apiClient;
EOF

# Configure Vite for development proxying to the backend server
echo "Configuring Vite proxy..."
cat <<EOF > vite.config.js
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// https://vitejs.dev/config/
export default defineConfig({
  plugins: [react()],
  server: {
    proxy: {
      // Proxy API requests to the backend server during development
      '/api': {
        target: 'http://localhost:3001',
        changeOrigin: true,
      },
    },
  },
})
EOF
cd ..
echo "✅ Client setup complete."


# --- Server (Node.js + Express) Setup ---
echo " Scaffolding the Node.js server..."
mkdir server
cd server
npm init -y > /dev/null 2>&1
echo "✅ Node.js project initialized. Installing dependencies..."
# Install all server-side dependencies
npm install express cors dotenv bcryptjs jsonwebtoken multer pdf-lib @prisma/client > /dev/null 2>&1
npm install -D nodemon prisma > /dev/null 2>&1
echo "✅ Server dependencies installed."

# Add a "dev" script to package.json for easy development startup
node -e "let pkg=require('./package.json'); pkg.scripts.dev='nodemon src/server.js'; require('fs').writeFileSync('package.json', JSON.stringify(pkg, null, 2));"


# Create the server's folder structure
mkdir -p src/api src/config src/middleware src/services uploads/templates uploads/attachments

# Create the main server entry point: src/server.js
cat <<EOF > src/server.js
require('dotenv').config();
const express = require('express');
const cors = require('cors');
const path = require('path');

const app = express();

// --- Middleware ---
app.use(cors()); // Enable Cross-Origin Resource Sharing
app.use(express.json()); // Parse JSON request bodies
app.use(express.urlencoded({ extended: true })); // Parse URL-encoded request bodies

// Serve static files from the 'uploads' directory
app.use('/uploads', express.static(path.join(__dirname, '../uploads')));

// --- API Routes ---
// TODO: Add your API routes here
// Example: app.use('/api/permits', require('./api/permits'));
// Example: app.use('/api/auth', require('./api/auth'));

// --- Serve React Frontend in Production ---
// This section should be active when you are ready to deploy
if (process.env.NODE_ENV === 'production') {
  app.use(express.static(path.join(__dirname, '../../client/dist')));

  // For any request that doesn't match an API route, send the React app
  app.get('*', (req, res) => {
    res.sendFile(path.resolve(__dirname, '../../client/dist', 'index.html'));
  });
}

const PORT = process.env.PORT || 3001;

// Listen on all available network interfaces
app.listen(PORT, '0.0.0.0', () => {
  console.log(\`✅ Server is running on port \${PORT}\`);
});
EOF

# Create a Prisma client configuration file
cat <<EOF > src/config/prisma.js
const { PrismaClient } = require('@prisma/client');
const prisma = new PrismaClient();
module.exports = prisma;
EOF

# Create an example environment file
cat <<EOF > .env.example
# --- Database ---
# Use a PostgreSQL connection string. Replace with your actual database credentials.
# Format: DATABASE_URL="postgresql://USER:PASSWORD@HOST:PORT/DATABASE?schema=public"
DATABASE_URL="postgresql://postgres:password@localhost:5432/permitpro?schema=public"

# --- Server Configuration ---
PORT=3001
NODE_ENV=development

# --- Authentication ---
# A strong, random secret key for signing JSON Web Tokens (JWT)
JWT_SECRET="replace-this-with-a-strong-random-secret"
JWT_EXPIRES_IN="1d"
EOF
# Copy the example to a working .env file
cp .env.example .env

# Initialize Prisma and create the schema file
npx prisma init > /dev/null 2>&1
echo "✅ Prisma initialized."

# Overwrite the default schema.prisma with our application-specific schema
cat <<EOF > prisma/schema.prisma
// This is your Prisma schema file.
// Learn more about it in the docs: https://pris.ly/d/prisma-schema

datasource db {
  provider = "postgresql"
  url      = env("DATABASE_URL")
}

generator client {
  provider = "prisma-client-js"
}

// --- Models ---

model User {
  id           Int      @id @default(autoincrement())
  email        String   @unique
  passwordHash String
  role         Role     @default(User)
  createdAt    DateTime @default(now())
}

enum Role {
  Admin
  User
}

model Customer {
  id             Int             @id @default(autoincrement())
  name           String
  email          String?
  phone          String?
  address        String?
  permitPackages PermitPackage[]
}

model Contractor {
  id             Int             @id @default(autoincrement())
  companyName    String
  licenseNumber  String          @unique
  contactPerson  String?
  email          String?
  phone          String?
  permitPackages PermitPackage[]
}

model PermitPackage {
  id           Int           @id @default(autoincrement())
  county       String
  status       String        @default("Draft") // e.g., Draft, Submitted, Approved
  createdAt    DateTime      @default(now())
  updatedAt    DateTime      @updatedAt
  customer     Customer      @relation(fields: [customerId], references: [id], onDelete: Cascade)
  customerId   Int
  contractor   Contractor    @relation(fields: [contractorId], references: [id], onDelete: Cascade)
  contractorId Int
  documents    Document[]
  checklist    PackageChecklistItem[]
}

model Document {
  id              Int           @id @default(autoincrement())
  fileName        String
  filePath        String        // Relative path on the server
  documentType    String        // e.g., 'Template', 'FilledForm', 'Attachment'
  uploadedAt      DateTime      @default(now())
  permitPackage   PermitPackage @relation(fields: [permitPackageId], references: [id], onDelete: Cascade)
  permitPackageId Int
}

model CountyChecklistItem {
  id          Int      @id @default(autoincrement())
  county      String   // e.g., "Miami-Dade", "Orange"
  itemName    String
  description String?
  items       PackageChecklistItem[]
  @@unique([county, itemName])
}

model PackageChecklistItem {
  id                      Int                 @id @default(autoincrement())
  isComplete              Boolean             @default(false)
  permitPackage           PermitPackage       @relation(fields: [permitPackageId], references: [id], onDelete: Cascade)
  permitPackageId         Int
  countyChecklistItem     CountyChecklistItem @relation(fields: [countyChecklistItemId], references: [id], onDelete: Cascade)
  countyChecklistItemId   Int
  @@unique([permitPackageId, countyChecklistItemId])
}
EOF
echo "✅ Server setup complete."

# --- Final Instructions ---
echo ""
echo "🎉 Success! Your project scaffolding is complete."
echo "------------------------------------------------"
echo ""
echo "Next Steps:"
echo "1.  Navigate to the server directory: cd permit-pro/server"
echo "2.  Update the 'DATABASE_URL' in the '.env' file with your PostgreSQL credentials."
echo "3.  Run the initial database migration: npx prisma migrate dev --name init"
echo "4.  Start the backend server: npm run dev"
echo "5.  In a new terminal, navigate to the client directory: cd permit-pro/client"
echo "6.  Start the frontend development server: npm run dev"
echo ""
echo "Your application will be running at http://localhost:5173"
echo "Happy coding! 💻"

