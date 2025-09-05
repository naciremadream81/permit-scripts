#!/bin/bash

# Verify we have all required commands
check_commands() {
  for cmd in node npm npx git; do
    if ! command -v $cmd &> /dev/null; then
      echo "Error: $cmd is not installed. Please install it before running this script."
      exit 1
    fi
  done
}

# Create the React app and install dependencies
create_project() {
  echo "Creating React application..."
  npx create-react-app building-permit-system --template typescript
  cd building-permit-system
  
  echo "Installing main dependencies..."
  npm install axios formik yup react-router-dom @mui/material @mui/icons-material pdf-lib react-pdf uuid @types/uuid
  
  echo "Installing dev dependencies..."
  npm install --save-dev @types/pdf-lib eslint-plugin-react-hooks prettier
  
  echo "Creating folder structure..."
  mkdir -p src/{api,components/{common,permit,customer,contractor},context,hooks,pages,types,utils,styles}
}

# Create all necessary files
create_files() {
  # API files
  cat > src/api/apiClient.ts << 'EOL'
import axios from 'axios';

const apiClient = axios.create({
  baseURL: process.env.REACT_APP_API_URL || 'http://localhost:5000/api',
  timeout: 10000,
  headers: {
    'Content-Type': 'application/json',
  },
});

apiClient.interceptors.request.use(
  (config) => {
    const token = localStorage.getItem('token');
    if (token) {
      config.headers['Authorization'] = `Bearer ${token}`;
    }
    return config;
  },
  (error) => {
    return Promise.reject(error);
  }
);

apiClient.interceptors.response.use(
  (response) => response,
  (error) => {
    if (error.response?.status === 401) {
      localStorage.removeItem('token');
      window.location.href = '/login';
    }
    return Promise.reject(error);
  }
);

export default apiClient;
EOL

  cat > src/api/permitApi.ts << 'EOL'
import apiClient from './apiClient';
import { Permit, PermitStatus } from '../types/Permit';

export const getPermits = async (searchParams?: {
  customerName?: string;
  status?: PermitStatus;
}): Promise<Permit[]> => {
  const response = await apiClient.get('/permits', { params: searchParams });
  return response.data;
};

export const getPermitById = async (id: string): Promise<Permit> => {
  const response = await apiClient.get(`/permits/${id}`);
  return response.data;
};

export const createPermit = async (permitData: Omit<Permit, 'id'>): Promise<Permit> => {
  const response = await apiClient.post('/permits', permitData);
  return response.data;
};

export const updatePermit = async (id: string, permitData: Partial<Permit>): Promise<Permit> => {
  const response = await apiClient.put(`/permits/${id}`, permitData);
  return response.data;
};

export const deletePermit = async (id: string): Promise<void> => {
  await apiClient.delete(`/permits/${id}`);
};

export const uploadPermitDocument = async (id: string, file: File): Promise<Permit> => {
  const formData = new FormData();
  formData.append('document', file);
  
  const response = await apiClient.post(`/permits/${id}/documents`, formData, {
    headers: {
      'Content-Type': 'multipart/form-data',
    },
  });
  return response.data;
};

export const generateFilledPDF = async (id: string): Promise<Blob> => {
  const response = await apiClient.get(`/permits/${id}/generate-pdf`, {
    responseType: 'blob',
  });
  return response.data;
};
EOL

  # Types
  cat > src/types/Permit.ts << 'EOL'
export enum PermitStatus {
  DRAFT = 'DRAFT',
  SUBMITTED = 'SUBMITTED',
  UNDER_REVIEW = 'UNDER_REVIEW',
  APPROVED = 'APPROVED',
  REJECTED = 'REJECTED',
  COMPLETED = 'COMPLETED',
}

export interface Document {
  id: string;
  name: string;
  url: string;
  uploadedAt: Date;
}

export interface Permit {
  id: string;
  permitNumber: string;
  customerId: string;
  contractorId: string;
  projectName: string;
  projectAddress: string;
  description: string;
  status: PermitStatus;
  submittedDate?: Date;
  reviewDate?: Date;
  approvalDate?: Date;
  completionDate?: Date;
  documents: Document[];
  createdAt: Date;
  updatedAt: Date;
}
EOL

  cat > src/types/Customer.ts << 'EOL'
export interface Customer {
  id: string;
  name: string;
  email: string;
  phone: string;
  address: string;
  createdAt: Date;
  updatedAt: Date;
}
EOL

  cat > src/types/Contractor.ts << 'EOL'
export interface Contractor {
  id: string;
  companyName: string;
  contactPerson: string;
  email: string;
  phone: string;
  licenseNumber: string;
  createdAt: Date;
  updatedAt: Date;
}
EOL

  # Utils
  cat > src/utils/pdfUtils.ts << 'EOL'
import { PDFDocument, PDFTextField } from 'pdf-lib';

export const fillPDFForm = async (pdfBytes: ArrayBuffer, formData: Record<string, string>): Promise<Uint8Array> => {
  const pdfDoc = await PDFDocument.load(pdfBytes);
  const form = pdfDoc.getForm();
  
  const fields = form.getFields();
  fields.forEach((field) => {
    const name = field.getName();
    if (formData[name] && field instanceof PDFTextField) {
      field.setText(formData[name]);
    }
  });
  
  return await pdfDoc.save();
};

export const mergePDFs = async (pdfs: ArrayBuffer[]): Promise<Uint8Array> => {
  const mergedPdf = await PDFDocument.create();
  
  for (const pdfBytes of pdfs) {
    const pdf = await PDFDocument.load(pdfBytes);
    const pages = await mergedPdf.copyPages(pdf, pdf.getPageIndices());
    pages.forEach((page) => mergedPdf.addPage(page));
  }
  
  return await mergedPdf.save();
};

export const downloadPDF = (pdfBytes: Uint8Array, fileName: string) => {
  const blob = new Blob([pdfBytes], { type: 'application/pdf' });
  const link = document.createElement('a');
  link.href = window.URL.createObjectURL(blob);
  link.download = fileName;
  link.click();
};
EOL

  # Context
  cat > src/context/AuthContext.tsx << 'EOL'
import React, { createContext, useContext, useState, useEffect, ReactNode } from 'react';
import apiClient from '../api/apiClient';
import { useNavigate } from 'react-router-dom';

interface AuthContextType {
  user: any;
  token: string | null;
  login: (email: string, password: string) => Promise<void>;
  logout: () => void;
  isAuthenticated: boolean;
  loading: boolean;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export const AuthProvider: React.FC<{ children: ReactNode }> = ({ children }) => {
  const [user, setUser] = useState<any>(null);
  const [token, setToken] = useState<string | null>(localStorage.getItem('token'));
  const [loading, setLoading] = useState(true);
  const navigate = useNavigate();

  useEffect(() => {
    const initializeAuth = async () => {
      const storedToken = localStorage.getItem('token');
      if (storedToken) {
        try {
          const response = await apiClient.get('/auth/me');
          setUser(response.data);
          setToken(storedToken);
        } catch (error) {
          logout();
        }
      }
      setLoading(false);
    };

    initializeAuth();
  }, []);

  const login = async (email: string, password: string) => {
    setLoading(true);
    try {
      const response = await apiClient.post('/auth/login', { email, password });
      const { token, user } = response.data;
      localStorage.setItem('token', token);
      apiClient.defaults.headers.common['Authorization'] = `Bearer ${token}`;
      setToken(token);
      setUser(user);
      navigate('/dashboard');
    } finally {
      setLoading(false);
    }
  };

  const logout = () => {
    localStorage.removeItem('token');
    delete apiClient.defaults.headers.common['Authorization'];
    setToken(null);
    setUser(null);
    navigate('/login');
  };

  const value = {
    user,
    token,
    login,
    logout,
    isAuthenticated: !!token,
    loading,
  };

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
};

export const useAuth = () => {
  const context = useContext(AuthContext);
  if (context === undefined) {
    throw new Error('useAuth must be used within an AuthProvider');
  }
  return context;
};
EOL

  # Components
  cat > src/components/common/LoadingSpinner.tsx << 'EOL'
import React from 'react';
import { CircularProgress, Box } from '@mui/material';

const LoadingSpinner: React.FC = () => {
  return (
    <Box display="flex" justifyContent="center" alignItems="center" minHeight="100px">
      <CircularProgress />
    </Box>
  );
};

export default LoadingSpinner;
EOL

  cat > src/components/permit/PermitList.tsx << 'EOL'
import React, { useState, useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { DataGrid, GridColDef, GridRowParams } from '@mui/x-data-grid';
import { Button, Box, TextField, Select, MenuItem, FormControl, InputLabel } from '@mui/material';
import { Search, Add } from '@mui/icons-material';
import { Permit, PermitStatus } from '../../types/Permit';
import { getPermits } from '../../api/permitApi';

const PermitList: React.FC = () => {
  const [permits, setPermits] = useState<Permit[]>([]);
  const [loading, setLoading] = useState<boolean>(true);
  const [searchTerm, setSearchTerm] = useState<string>('');
  const [statusFilter, setStatusFilter] = useState<PermitStatus | 'all'>('all');
  const navigate = useNavigate();

  useEffect(() => {
    const fetchPermits = async () => {
      try {
        setLoading(true);
        const params = {
          ...(searchTerm && { customerName: searchTerm }),
          ...(statusFilter !== 'all' && { status: statusFilter }),
        };
        const data = await getPermits(params);
        setPermits(data);
      } catch (error) {
        console.error('Error fetching permits:', error);
      } finally {
        setLoading(false);
      }
    };

    fetchPermits();
  }, [searchTerm, statusFilter]);

  const columns: GridColDef[] = [
    { field: 'permitNumber', headerName: 'Permit #', width: 120 },
    { field: 'projectName', headerName: 'Project Name', width: 200 },
    { field: 'projectAddress', headerName: 'Address', width: 250 },
    {
      field: 'status',
      headerName: 'Status',
      width: 150,
      renderCell: (params) => (
        <Box
          sx={{
            color: getStatusColor(params.value),
            fontWeight: 'bold',
            textTransform: 'capitalize',
          }}
        >
          {params.value}
        </Box>
      ),
    },
    { field: 'submittedDate', headerName: 'Submitted', width: 150, valueFormatter: formatDate },
    { field: 'approvalDate', headerName: 'Approved', width: 150, valueFormatter: formatDate },
    {
      field: 'actions',
      headerName: 'Actions',
      width: 150,
      renderCell: (params) => (
        <Button
          variant="outlined"
          size="small"
          onClick={() => navigate(`/permits/${params.row.id}`)}
        >
          View
        </Button>
      ),
    },
  ];

  const getStatusColor = (status: PermitStatus) => {
    switch (status) {
      case PermitStatus.APPROVED:
        return 'success.main';
      case PermitStatus.REJECTED:
        return 'error.main';
      case PermitStatus.UNDER_REVIEW:
        return 'warning.main';
      default:
        return 'text.primary';
    }
  };

  function formatDate(params: any) {
    if (!params.value) return '-';
    return new Date(params.value).toLocaleDateString();
  }

  return (
    <Box sx={{ height: '100%', display: 'flex', flexDirection: 'column' }}>
      <Box sx={{ mb: 2, display: 'flex', gap: 2, alignItems: 'center' }}>
        <TextField
          variant="outlined"
          size="small"
          placeholder="Search by customer..."
          InputProps={{
            startAdornment: <Search color="action" sx={{ mr: 1 }} />,
          }}
          value={searchTerm}
          onChange={(e) => setSearchTerm(e.target.value)}
          sx={{ flex: 1, maxWidth: 400 }}
        />
        <FormControl size="small" sx={{ minWidth: 150 }}>
          <InputLabel>Status</InputLabel>
          <Select
            value={statusFilter}
            label="Status"
            onChange={(e) => setStatusFilter(e.target.value as PermitStatus | 'all')}
          >
            <MenuItem value="all">All Statuses</MenuItem>
            {Object.values(PermitStatus).map((status) => (
              <MenuItem key={status} value={status}>
                {status}
              </MenuItem>
            ))}
          </Select>
        </FormControl>
        <Button
          variant="contained"
          startIcon={<Add />}
          onClick={() => navigate('/permits/new')}
        >
          New Permit
        </Button>
      </Box>
      <Box sx={{ flex: 1 }}>
        <DataGrid
          rows={permits}
          columns={columns}
          loading={loading}
          pageSize={10}
          rowsPerPageOptions={[10, 25, 50]}
          disableSelectionOnClick
          onRowClick={(params: GridRowParams) => navigate(`/permits/${params.id}`)}
          sx={{
            '& .MuiDataGrid-cell:focus': {
              outline: 'none',
            },
          }}
        />
      </Box>
    </Box>
  );
};

export default PermitList;
EOL

  # Pages
  cat > src/pages/Permits.tsx << 'EOL'
import React from 'react';
import { Box, Typography } from '@mui/material';
import PermitList from '../components/permit/PermitList';

const PermitsPage: React.FC = () => {
  return (
    <Box sx={{ p: 3 }}>
      <Typography variant="h4" gutterBottom>
        Permit Management
      </Typography>
      <PermitList />
    </Box>
  );
};

export default PermitsPage;
EOL

  # App.tsx
  cat > src/App.tsx << 'EOL'
import React from 'react';
import { BrowserRouter as Router, Routes, Route } from 'react-router-dom';
import { ThemeProvider, createTheme } from '@mui/material/styles';
import CssBaseline from '@mui/material/CssBaseline';
import { AuthProvider } from './context/AuthContext';
import Layout from './components/common/Layout';
import Dashboard from './pages/Dashboard';
import Permits from './pages/Permits';
import Login from './pages/Login';
import RequireAuth from './components/common/RequireAuth';

const theme = createTheme({
  palette: {
    mode: 'light',
    primary: {
      main: '#1976d2',
    },
    secondary: {
      main: '#dc004e',
    },
  },
});

const App: React.FC = () => {
  return (
    <ThemeProvider theme={theme}>
      <CssBaseline />
      <Router>
        <AuthProvider>
          <Routes>
            <Route path="/login" element={<Login />} />
            <Route element={<RequireAuth><Layout /></RequireAuth>}>
              <Route path="/" element={<Dashboard />} />
              <Route path="/permits" element={<Permits />} />
              <Route path="/permits/:id" element={<PermitDetails />} />
              <Route path="/permits/new" element={<PermitForm />} />
            </Route>
          </Routes>
        </AuthProvider>
      </Router>
    </ThemeProvider>
  );
};

export default App;
EOL

  # Create empty files for components we'll implement later
  touch src/components/common/{Layout.tsx,Navbar.tsx,RequireAuth.tsx,ErrorMessage.tsx}
  touch src/components/permit/{PermitForm.tsx,PermitDetails.tsx,PDFViewer.tsx}
  touch src/components/customer/{CustomerList.tsx,CustomerForm.tsx}
  touch src/components/contractor/{ContractorList.tsx,ContractorForm.tsx}
  touch src/pages/{Dashboard.tsx,Login.tsx,Customers.tsx,Contractors.tsx}
  touch src/hooks/{useAuth.ts,useApi.ts}
  touch src/styles/{theme.ts,globalStyles.ts}
}

# Initialize git repository
init_git() {
  echo "Initializing git repository..."
  git init
  git add .
  git commit -m "Initial commit - Building Permit System setup"
}

# Main execution
main() {
  check_commands
  create_project
  create_files
  init_git
  
  echo ""
  echo "Building Permit System has been successfully set up!"
  echo "To start the development server, run:"
  echo "cd building-permit-system && npm start"
}

main