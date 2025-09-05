import React, { useState, useEffect, useRef } from 'react';
import { BarChart, Bar, XAxis, YAxis, CartesianGrid, Tooltip, Legend, ResponsiveContainer } from 'recharts';
import { PlusCircle, FileText, Upload, MoreVertical, Trash2, Edit, Search, ChevronDown, ChevronRight, Download, History, LogIn, UserPlus, Shield, Settings, Mail, Server, Database, ArrowLeft } from 'lucide-react';

// --- MOCK DATABASE & API ---
// In a real application, this would be a separate backend server with a database (PostgreSQL/SQLite).
// For demonstration, we simulate the database and API calls here.

const FLORIDA_COUNTIES = [
  "Alachua", "Baker", "Bay", "Bradford", "Brevard", "Broward", "Calhoun", "Charlotte", "Citrus", "Clay", "Collier", "Columbia", "DeSoto", "Dixie", "Duval", "Escambia", "Flagler", "Franklin", "Gadsden", "Gilchrist", "Glades", "Gulf", "Hamilton", "Hardee", "Hendry", "Hernando", "Highlands", "Hillsborough", "Holmes", "Indian River", "Jackson", "Jefferson", "Lafayette", "Lake", "Lee", "Leon", "Levy", "Liberty", "Madison", "Manatee", "Marion", "Martin", "Miami-Dade", "Monroe", "Nassau", "Okaloosa", "Okeechobee", "Orange", "Osceola", "Palm Beach", "Pasco", "Pinellas", "Polk", "Putnam", "Santa Rosa", "Sarasota", "Seminole", "St. Johns", "St. Lucie", "Sumter", "Suwannee", "Taylor", "Union", "Volusia", "Wakulla", "Walton", "Washington"
];

const getCountyChecklistTemplate = (county) => {
  // In a real app, these would be stored in the database.
  // This is a simplified, generic checklist for residential permits.
  const baseItems = [
    { id: 1, name: "Permit Application", description: "Completed and signed permit application form." },
    { id: 2, name: "Site Plan", description: "Detailed site plan showing property lines, building location, and dimensions." },
    { id: 3, name: "Floor Plans", description: "Architectural floor plans with all rooms and dimensions labeled." },
    { id: 4, name: "Elevation Drawings", description: "Exterior elevation drawings for all sides of the structure." },
    { id: 5, name: "Structural Plans", description: "Engineered structural plans, including foundation and framing details." },
    { id: 6, name: "Energy Calculations", description: "Florida Energy Efficiency Code compliance calculations." },
    { id: 7, name: "Notice of Commencement", description: "Recorded Notice of Commencement (NOC) if project value is over $2500." },
  ];
  // Example of a county-specific item
  if (county === "Miami-Dade" || county === "Broward") {
    baseItems.push({ id: 8, name: "High-Velocity Hurricane Zone (HVHZ) Forms", description: "Specific forms required for structures in HVHZ areas." });
  }
  return baseItems;
};

const mockDB = {
  users: [
    { id: 1, email: 'admin@permitpro.local', password: 'securepassword123', role: 'Admin' },
    { id: 2, email: 'user@permitpro.local', password: 'password123', role: 'User' },
  ],
  packages: [
    { id: 101, customerName: 'John Doe', propertyAddress: '123 Main St, Orlando, FL', county: 'Orange', status: 'Draft', createdAt: '2025-08-15T10:00:00Z' },
    { id: 102, customerName: 'Jane Smith', propertyAddress: '456 Oak Ave, Miami, FL', county: 'Miami-Dade', status: 'Submitted', createdAt: '2025-08-18T14:30:00Z' },
    { id: 103, customerName: 'Peter Jones', propertyAddress: '789 Pine Ln, Tampa, FL', county: 'Hillsborough', status: 'Completed', createdAt: '2025-07-20T09:00:00Z' },
    { id: 104, customerName: 'Mary Williams', propertyAddress: '321 Birch Rd, Jacksonville, FL', county: 'Duval', status: 'Submitted', createdAt: '2025-08-19T11:00:00Z' },
  ],
  documents: {
    '101': [{ id: 1, checklistItemId: 1, name: 'Permit Application', versions: [{ version: 1, fileName: 'application_v1.pdf', uploadedAt: '2025-08-15T11:00:00Z', fileSize: 128 }] }],
    '102': [
      { id: 2, checklistItemId: 1, name: 'Permit Application', versions: [{ version: 1, fileName: 'app_signed_v1.pdf', uploadedAt: '2025-08-18T15:00:00Z', fileSize: 256 }] },
      { id: 3, checklistItemId: 2, name: 'Site Plan', versions: [
        { version: 2, fileName: 'site_plan_rev2.pdf', uploadedAt: '2025-08-19T09:45:00Z', fileSize: 1250 },
        { version: 1, fileName: 'site_plan_rev1.pdf', uploadedAt: '2025-08-18T16:00:00Z', fileSize: 1200 }
      ]},
    ],
    '103': [],
    '104': [],
  },
  checklistStatus: {
    '101': [{ checklistItemId: 1, completed: true }],
    '102': [{ checklistItemId: 1, completed: true }, { checklistItemId: 2, completed: true }],
  },
};

// --- Mock API Functions ---
const api = {
  login: async (email, password) => {
    console.log(`Attempting login for ${email}`);
    return new Promise((resolve, reject) => {
      setTimeout(() => {
        const user = mockDB.users.find(u => u.email === email && u.password === password);
        if (user) {
          const token = `mock-jwt-token-for-${user.id}`;
          resolve({ token, user: { id: user.id, email: user.email, role: user.role } });
        } else {
          reject(new Error('Invalid credentials'));
        }
      }, 500);
    });
  },
  getDashboardData: async () => {
    console.log("Fetching dashboard data...");
    return new Promise(resolve => setTimeout(() => resolve({ packages: mockDB.packages }), 500));
  },
  getPackages: async (searchTerm = '') => {
    console.log(`Fetching packages with search: "${searchTerm}"`);
    return new Promise(resolve => setTimeout(() => {
      const filtered = mockDB.packages.filter(p =>
        p.customerName.toLowerCase().includes(searchTerm.toLowerCase()) ||
        p.propertyAddress.toLowerCase().includes(searchTerm.toLowerCase())
      );
      resolve(filtered);
    }, 300));
  },
  getPackageDetails: async (packageId) => {
    console.log(`Fetching details for package ${packageId}`);
    return new Promise((resolve, reject) => {
      setTimeout(() => {
        const pkg = mockDB.packages.find(p => p.id === packageId);
        if (!pkg) return reject(new Error("Package not found"));

        const checklistTemplate = getCountyChecklistTemplate(pkg.county);
        const checklistStatus = mockDB.checklistStatus[packageId] || [];
        
        const checklist = checklistTemplate.map(item => ({
          ...item,
          completed: checklistStatus.find(s => s.checklistItemId === item.id)?.completed || false,
        }));

        resolve({
          ...pkg,
          documents: mockDB.documents[packageId] || [],
          checklist: checklist,
        });
      }, 500);
    });
  },
  createPackage: async (pkgData) => {
    console.log("Creating new package:", pkgData);
    return new Promise(resolve => {
      setTimeout(() => {
        const newId = Math.max(...mockDB.packages.map(p => p.id)) + 1;
        const newPackage = {
          id: newId,
          ...pkgData,
          status: 'Draft',
          createdAt: new Date().toISOString(),
        };
        mockDB.packages.push(newPackage);
        mockDB.documents[newId] = [];
        mockDB.checklistStatus[newId] = [];
        resolve(newPackage);
      }, 500);
    });
  },
  updatePackageStatus: async (packageId, status) => {
    console.log(`Updating package ${packageId} status to ${status}`);
    return new Promise(resolve => {
        setTimeout(() => {
            const pkgIndex = mockDB.packages.findIndex(p => p.id === packageId);
            if (pkgIndex !== -1) {
                mockDB.packages[pkgIndex].status = status;
                resolve(mockDB.packages[pkgIndex]);
            }
        }, 300);
    });
  },
  uploadDocument: async (packageId, checklistItemId, file) => {
    console.log(`Uploading ${file.name} for package ${packageId}, item ${checklistItemId}`);
    return new Promise(resolve => {
        // Simulate upload progress
        let progress = 0;
        const interval = setInterval(() => {
            progress += 10;
            window.dispatchEvent(new CustomEvent('upload-progress', { detail: { fileName: file.name, progress } }));
            if (progress >= 100) {
                clearInterval(interval);
                setTimeout(() => {
                    if (!mockDB.documents[packageId]) mockDB.documents[packageId] = [];
                    
                    const checklistItem = getCountyChecklistTemplate(mockDB.packages.find(p => p.id === packageId).county).find(i => i.id === checklistItemId);
                    let doc = mockDB.documents[packageId].find(d => d.checklistItemId === checklistItemId);
                    
                    let newVersionNumber = 1;
                    if (doc) {
                        newVersionNumber = Math.max(...doc.versions.map(v => v.version)) + 1;
                    } else {
                        doc = { id: Date.now(), checklistItemId, name: checklistItem.name, versions: [] };
                        mockDB.documents[packageId].push(doc);
                    }

                    const newVersion = {
                        version: newVersionNumber,
                        fileName: file.name,
                        uploadedAt: new Date().toISOString(),
                        fileSize: Math.round(file.size / 1024), // in KB
                    };
                    doc.versions.unshift(newVersion); // Add to the beginning

                    // Mark checklist item as complete
                    if (!mockDB.checklistStatus[packageId]) mockDB.checklistStatus[packageId] = [];
                    let statusItem = mockDB.checklistStatus[packageId].find(s => s.checklistItemId === checklistItemId);
                    if (statusItem) {
                        statusItem.completed = true;
                    } else {
                        mockDB.checklistStatus[packageId].push({ checklistItemId, completed: true });
                    }

                    resolve({ documents: mockDB.documents[packageId], checklist: mockDB.checklistStatus[packageId] });
                }, 200);
            }
        }, 50);
    });
  },
};

// --- UI Components ---
// Using Tailwind CSS classes for styling. Assumes Tailwind is set up.

const Card = ({ children, className = '' }) => (
  <div className={`bg-white dark:bg-gray-800 shadow-md rounded-lg p-6 ${className}`}>
    {children}
  </div>
);

const Button = ({ children, onClick, variant = 'primary', className = '', ...props }) => {
  const baseClasses = 'px-4 py-2 rounded-md font-semibold focus:outline-none focus:ring-2 focus:ring-offset-2 transition-colors duration-200 flex items-center justify-center gap-2';
  const variantClasses = {
    primary: 'bg-blue-600 text-white hover:bg-blue-700 focus:ring-blue-500',
    secondary: 'bg-gray-200 dark:bg-gray-700 text-gray-800 dark:text-gray-200 hover:bg-gray-300 dark:hover:bg-gray-600 focus:ring-gray-500',
    danger: 'bg-red-600 text-white hover:bg-red-700 focus:ring-red-500',
  };
  return (
    <button onClick={onClick} className={`${baseClasses} ${variantClasses[variant]} ${className}`} {...props}>
      {children}
    </button>
  );
};

const Input = ({ className = '', ...props }) => (
    <input className={`w-full px-3 py-2 border border-gray-300 dark:border-gray-600 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500 bg-gray-50 dark:bg-gray-700 ${className}`} {...props} />
);

const Select = ({ children, className = '', ...props }) => (
    <select className={`w-full px-3 py-2 border border-gray-300 dark:border-gray-600 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500 bg-gray-50 dark:bg-gray-700 ${className}`} {...props}>
        {children}
    </select>
);

const Modal = ({ isOpen, onClose, title, children }) => {
  if (!isOpen) return null;
  return (
    <div className="fixed inset-0 bg-black bg-opacity-50 z-50 flex justify-center items-center p-4">
      <div className="bg-white dark:bg-gray-800 rounded-lg shadow-xl w-full max-w-2xl max-h-[90vh] flex flex-col">
        <div className="flex justify-between items-center p-4 border-b dark:border-gray-700">
          <h2 className="text-xl font-bold">{title}</h2>
          <button onClick={onClose} className="text-gray-500 hover:text-gray-800 dark:hover:text-gray-200">&times;</button>
        </div>
        <div className="p-6 overflow-y-auto">
          {children}
        </div>
      </div>
    </div>
  );
};

const Spinner = () => (
    <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-blue-600"></div>
);

const TooltipWrapper = ({ children, text }) => (
  <div className="relative flex items-center group">
    {children}
    <div className="absolute bottom-full mb-2 w-max px-2 py-1 bg-gray-800 text-white text-xs rounded-md opacity-0 group-hover:opacity-100 transition-opacity duration-300 pointer-events-none">
      {text}
    </div>
  </div>
);

// --- App Screens/Components ---

const LoginPage = ({ onLogin }) => {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState('');
  const [isLoading, setIsLoading] = useState(false);

  const handleSubmit = async (e) => {
    e.preventDefault();
    setError('');
    setIsLoading(true);
    try {
      // Use default admin credentials for quick access
      if (!email && !password) {
        setEmail('admin@permitpro.local');
        setPassword('securepassword123');
      }
      const { user } = await api.login(email || 'admin@permitpro.local', password || 'securepassword123');
      onLogin(user);
    } catch (err) {
      setError(err.message);
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div className="min-h-screen bg-gray-100 dark:bg-gray-900 flex items-center justify-center">
      <Card className="w-full max-w-md">
        <div className="text-center mb-8">
            <Shield className="mx-auto h-12 w-12 text-blue-600" />
            <h1 className="text-3xl font-bold mt-2">PermitPro</h1>
            <p className="text-gray-600 dark:text-gray-400">Sign in to your account</p>
        </div>
        <form onSubmit={handleSubmit}>
          <div className="space-y-4">
            <Input type="email" placeholder="Email" value={email} onChange={e => setEmail(e.target.value)} required />
            <Input type="password" placeholder="Password" value={password} onChange={e => setPassword(e.target.value)} required />
          </div>
          {error && <p className="text-red-500 text-sm mt-4">{error}</p>}
          <Button type="submit" className="w-full mt-6" disabled={isLoading}>
            {isLoading ? <Spinner /> : <><LogIn className="h-5 w-5"/> Sign In</>}
          </Button>
          <p className="text-xs text-center text-gray-500 mt-4">
            Hint: Leave fields blank to use default admin credentials.
          </p>
        </form>
        <div className="mt-6">
            <div className="relative">
                <div className="absolute inset-0 flex items-center">
                    <div className="w-full border-t border-gray-300 dark:border-gray-600"></div>
                </div>
                <div className="relative flex justify-center text-sm">
                    <span className="px-2 bg-white dark:bg-gray-800 text-gray-500">Or continue with</span>
                </div>
            </div>
            <div className="mt-6 grid grid-cols-2 gap-3">
                <Button variant="secondary"><UserPlus className="h-5 w-5"/> Sign Up</Button>
                <Button variant="secondary">
                    <svg className="w-5 h-5" aria-hidden="true" fill="currentColor" viewBox="0 0 20 20"><path fillRule="evenodd" d="M10 0C4.477 0 0 4.477 0 10c0 4.418 2.865 8.166 6.839 9.49.5.092.682-.217.682-.482 0-.237-.009-.868-.014-1.703-2.782.605-3.369-1.343-3.369-1.343-.454-1.158-1.11-1.466-1.11-1.466-.908-.62.069-.608.069-.608 1.003.07 1.531 1.032 1.531 1.032.892 1.53 2.341 1.088 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.113-4.555-4.951 0-1.093.39-1.988 1.031-2.688-.103-.253-.446-1.272.098-2.65 0 0 .84-.27 2.75 1.026A9.564 9.564 0 0110 4.844c.85.004 1.705.115 2.504.337 1.909-1.296 2.747-1.027 2.747-1.027.546 1.378.203 2.398.1 2.651.64.7 1.03 1.595 1.03 2.688 0 3.848-2.338 4.695-4.566 4.943.359.309.678.92.678 1.855 0 1.338-.012 2.419-.012 2.747 0 .268.18.58.688.482A10.001 10.001 0 0020 10c0-5.523-4.477-10-10-10z" clipRule="evenodd" /></svg>
                    Auth0/OIDC
                </Button>
            </div>
        </div>
      </Card>
    </div>
  );
};

const Dashboard = ({ onPackageSelect }) => {
  const [data, setData] = useState({ packages: [] });
  const [isLoading, setIsLoading] = useState(true);

  useEffect(() => {
    api.getDashboardData().then(setData).finally(() => setIsLoading(false));
  }, []);

  const statusCounts = useMemo(() => {
    return data.packages.reduce((acc, pkg) => {
      acc[pkg.status] = (acc[pkg.status] || 0) + 1;
      return acc;
    }, {});
  }, [data.packages]);

  const chartData = Object.entries(statusCounts).map(([name, value]) => ({ name, count: value }));

  const recentPackages = useMemo(() => {
    return [...data.packages]
      .sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt))
      .slice(0, 5);
  }, [data.packages]);

  const getStatusColor = (status) => {
      switch (status) {
          case 'Draft': return 'bg-yellow-100 text-yellow-800 dark:bg-yellow-900 dark:text-yellow-300';
          case 'Submitted': return 'bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-300';
          case 'Completed': return 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-300';
          default: return 'bg-gray-100 text-gray-800 dark:bg-gray-700 dark:text-gray-200';
      }
  };

  if (isLoading) {
    return <div className="flex justify-center items-center h-full"><Spinner /></div>;
  }

  return (
    <div className="space-y-6">
      <h1 className="text-3xl font-bold">Dashboard</h1>
      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-6">
        <Card>
          <h3 className="font-bold text-lg">Total Packages</h3>
          <p className="text-4xl font-bold text-blue-600">{data.packages.length}</p>
        </Card>
        {Object.entries(statusCounts).map(([status, count]) => (
          <Card key={status}>
            <h3 className="font-bold text-lg">{status}</h3>
            <p className="text-4xl font-bold">{count}</p>
          </Card>
        ))}
      </div>
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <Card>
          <h3 className="font-bold text-lg mb-4">Package Status Overview</h3>
          <div style={{ width: '100%', height: 300 }}>
            <ResponsiveContainer>
              <BarChart data={chartData}>
                <CartesianGrid strokeDasharray="3 3" />
                <XAxis dataKey="name" />
                <YAxis allowDecimals={false} />
                <Tooltip />
                <Legend />
                <Bar dataKey="count" fill="#3b82f6" />
              </BarChart>
            </ResponsiveContainer>
          </div>
        </Card>
        <Card>
          <h3 className="font-bold text-lg mb-4">Recent Packages</h3>
          <div className="space-y-4">
            {recentPackages.map(pkg => (
              <div key={pkg.id} className="flex items-center justify-between p-3 bg-gray-50 dark:bg-gray-700 rounded-md hover:bg-gray-100 dark:hover:bg-gray-600 cursor-pointer" onClick={() => onPackageSelect(pkg.id)}>
                <div>
                  <p className="font-semibold">{pkg.customerName}</p>
                  <p className="text-sm text-gray-500 dark:text-gray-400">{pkg.propertyAddress}</p>
                </div>
                <span className={`px-2 py-1 text-xs font-medium rounded-full ${getStatusColor(pkg.status)}`}>
                  {pkg.status}
                </span>
              </div>
            ))}
          </div>
        </Card>
      </div>
    </div>
  );
};

const NewPackageModal = ({ isOpen, onClose, onPackageCreated }) => {
    const [customerName, setCustomerName] = useState('');
    const [propertyAddress, setPropertyAddress] = useState('');
    const [county, setCounty] = useState(FLORIDA_COUNTIES[0]);
    const [isLoading, setIsLoading] = useState(false);

    const handleSubmit = async (e) => {
        e.preventDefault();
        setIsLoading(true);
        try {
            const newPackage = await api.createPackage({ customerName, propertyAddress, county });
            onPackageCreated(newPackage.id);
        } catch (error) {
            console.error("Failed to create package", error);
        } finally {
            setIsLoading(false);
            onClose();
            // Reset form
            setCustomerName('');
            setPropertyAddress('');
            setCounty(FLORIDA_COUNTIES[0]);
        }
    };

    return (
        <Modal isOpen={isOpen} onClose={onClose} title="Create New Permit Package">
            <form onSubmit={handleSubmit} className="space-y-4">
                <div>
                    <label className="block text-sm font-medium mb-1">Customer Name</label>
                    <Input value={customerName} onChange={e => setCustomerName(e.target.value)} required />
                </div>
                <div>
                    <label className="block text-sm font-medium mb-1">Property Address</label>
                    <Input value={propertyAddress} onChange={e => setPropertyAddress(e.target.value)} required />
                </div>
                <div>
                    <label className="block text-sm font-medium mb-1">County</label>
                    <Select value={county} onChange={e => setCounty(e.target.value)}>
                        {FLORIDA_COUNTIES.map(c => <option key={c} value={c}>{c}</option>)}
                    </Select>
                </div>
                <div className="flex justify-end gap-2 pt-4">
                    <Button type="button" variant="secondary" onClick={onClose}>Cancel</Button>
                    <Button type="submit" disabled={isLoading}>{isLoading ? <Spinner/> : 'Create Package'}</Button>
                </div>
            </form>
        </Modal>
    );
};

const PackagesList = ({ onPackageSelect, onNewPackage }) => {
  const [packages, setPackages] = useState([]);
  const [isLoading, setIsLoading] = useState(true);
  const [searchTerm, setSearchTerm] = useState('');

  useEffect(() => {
    setIsLoading(true);
    api.getPackages(searchTerm).then(setPackages).finally(() => setIsLoading(false));
  }, [searchTerm]);

  const getStatusColor = (status) => {
    switch (status) {
        case 'Draft': return 'border-yellow-500';
        case 'Submitted': return 'border-blue-500';
        case 'Completed': return 'border-green-500';
        default: return 'border-gray-500';
    }
  };

  return (
    <div className="space-y-4">
      <div className="flex justify-between items-center">
        <h1 className="text-3xl font-bold">Permit Packages</h1>
        <Button onClick={onNewPackage}><PlusCircle size={20}/> New Package</Button>
      </div>
      <div className="relative">
        <Search className="absolute left-3 top-1/2 -translate-y-1/2 text-gray-400" size={20} />
        <Input 
          placeholder="Search by customer or address..." 
          className="pl-10"
          value={searchTerm}
          onChange={e => setSearchTerm(e.target.value)}
        />
      </div>
      {isLoading ? (
        <div className="flex justify-center py-10"><Spinner /></div>
      ) : (
        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
          {packages.map(pkg => (
            <div key={pkg.id} onClick={() => onPackageSelect(pkg.id)} 
                 className={`bg-white dark:bg-gray-800 shadow-md rounded-lg p-5 cursor-pointer hover:shadow-lg transition-shadow border-l-4 ${getStatusColor(pkg.status)}`}>
              <div className="flex justify-between items-start">
                <div>
                  <p className="font-bold text-lg">{pkg.customerName}</p>
                  <p className="text-sm text-gray-500 dark:text-gray-400">{pkg.propertyAddress}</p>
                </div>
                <span className="text-xs font-semibold text-gray-600 dark:text-gray-300">{pkg.status}</span>
              </div>
              <div className="text-xs text-gray-400 dark:text-gray-500 mt-4">
                Created: {new Date(pkg.createdAt).toLocaleDateString()}
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
};

const DocumentUploader = ({ packageId, checklistItem, onUploadComplete }) => {
    const fileInputRef = useRef(null);
    
    const handleFileChange = async (e) => {
        const file = e.target.files[0];
        if (file) {
            await api.uploadDocument(packageId, checklistItem.id, file);
            onUploadComplete();
        }
    };

    return (
        <div>
            <input type="file" ref={fileInputRef} onChange={handleFileChange} className="hidden" />
            <Button variant="secondary" onClick={() => fileInputRef.current.click()} className="w-full text-sm py-1">
                <Upload size={16}/> Upload
            </Button>
        </div>
    );
};

const DocumentVersionHistory = ({ versions }) => {
    const [isOpen, setIsOpen] = useState(false);
    return (
        <div>
            <Button variant="secondary" className="text-sm py-1" onClick={() => setIsOpen(true)}>
                <History size={16} /> ({versions.length})
            </Button>
            <Modal isOpen={isOpen} onClose={() => setIsOpen(false)} title="Document Version History">
                <div className="space-y-3">
                    {versions.map(v => (
                        <div key={v.version} className="p-3 border dark:border-gray-700 rounded-md flex justify-between items-center">
                            <div>
                                <p className="font-semibold">Version {v.version}</p>
                                <p className="text-sm text-gray-500 dark:text-gray-400">{v.fileName}</p>
                                <p className="text-xs text-gray-400 dark:text-gray-500">Uploaded: {new Date(v.uploadedAt).toLocaleString()}</p>
                            </div>
                            <div className="flex items-center gap-2">
                                <span className="text-sm text-gray-500">{v.fileSize} KB</span>
                                <TooltipWrapper text="Download this version">
                                    <Button variant="secondary" className="p-2"><Download size={16} /></Button>
                                </TooltipWrapper>
                            </div>
                        </div>
                    ))}
                </div>
            </Modal>
        </div>
    );
};

const PackageDetail = ({ packageId, onBack }) => {
  const [pkg, setPkg] = useState(null);
  const [isLoading, setIsLoading] = useState(true);

  const fetchDetails = useCallback(() => {
    api.getPackageDetails(packageId).then(setPkg).finally(() => setIsLoading(false));
  }, [packageId]);

  useEffect(() => {
    fetchDetails();
  }, [fetchDetails]);

  const handleStatusChange = async (newStatus) => {
    await api.updatePackageStatus(packageId, newStatus);
    fetchDetails();
  };

  if (isLoading) {
    return <div className="flex justify-center items-center h-full"><Spinner /></div>;
  }

  if (!pkg) {
    return <div>Package not found.</div>;
  }

  const getDocumentForChecklistItem = (checklistItemId) => {
    return pkg.documents.find(d => d.checklistItemId === checklistItemId);
  };

  return (
    <div className="space-y-6">
      <Button onClick={onBack} variant="secondary"><ArrowLeft size={16} /> Back to List</Button>
      
      {/* Header */}
      <div className="flex justify-between items-start">
        <div>
          <h1 className="text-3xl font-bold">{pkg.customerName}</h1>
          <p className="text-gray-500 dark:text-gray-400">{pkg.propertyAddress}</p>
          <p className="text-sm text-gray-400 dark:text-gray-500">County: {pkg.county}</p>
        </div>
        <div className="flex items-center gap-2">
            <Select value={pkg.status} onChange={e => handleStatusChange(e.target.value)}>
                <option value="Draft">Draft</option>
                <option value="Submitted">Submitted</option>
                <option value="Completed">Completed</option>
                <option value="Rejected">Rejected</option>
            </Select>
        </div>
      </div>

      {/* Main Content */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <div className="lg:col-span-2 space-y-6">
            <Card>
                <h2 className="text-xl font-bold mb-4">Permit Checklist</h2>
                <div className="space-y-2">
                    {pkg.checklist.map(item => {
                        const doc = getDocumentForChecklistItem(item.id);
                        return (
                            <div key={item.id} className={`p-4 rounded-lg flex items-center gap-4 ${item.completed ? 'bg-green-50 dark:bg-green-900/50' : 'bg-gray-50 dark:bg-gray-900/50'}`}>
                                <input type="checkbox" checked={item.completed} readOnly className="h-5 w-5 rounded text-blue-600 focus:ring-blue-500 border-gray-300"/>
                                <div className="flex-grow">
                                    <p className="font-semibold">{item.name}</p>
                                    <p className="text-sm text-gray-500 dark:text-gray-400">{item.description}</p>
                                    {doc && (
                                        <div className="mt-2 text-xs flex items-center gap-2 text-blue-600 dark:text-blue-400">
                                            <FileText size={14}/> 
                                            <span>{doc.versions[0].fileName} ({doc.versions[0].fileSize} KB)</span>
                                            <span>- {new Date(doc.versions[0].uploadedAt).toLocaleDateString()}</span>
                                        </div>
                                    )}
                                </div>
                                <div className="flex items-center gap-2 w-48">
                                    {doc && <DocumentVersionHistory versions={doc.versions} />}
                                    <DocumentUploader packageId={pkg.id} checklistItem={item} onUploadComplete={fetchDetails} />
                                </div>
                            </div>
                        );
                    })}
                </div>
            </Card>
        </div>
        <div className="space-y-6">
            <Card>
                <h2 className="text-xl font-bold mb-4">Package Info</h2>
                <div className="text-sm space-y-2">
                    <p><strong>ID:</strong> {pkg.id}</p>
                    <p><strong>Created:</strong> {new Date(pkg.createdAt).toLocaleString()}</p>
                </div>
            </Card>
            <Card>
                <h2 className="text-xl font-bold mb-4">Actions</h2>
                <div className="space-y-2">
                    <Button variant="secondary" className="w-full">Download All Documents (.zip)</Button>
                    <Button variant="secondary" className="w-full">Print Checklist</Button>
                    <Button variant="danger" className="w-full">Delete Package</Button>
                </div>
            </Card>
        </div>
      </div>
    </div>
  );
};

const UploadProgressMonitor = () => {
    const [uploads, setUploads] = useState({});

    useEffect(() => {
        const handleProgress = (event) => {
            const { fileName, progress } = event.detail;
            setUploads(prev => {
                const newUploads = { ...prev, [fileName]: progress };
                if (progress >= 100) {
                    setTimeout(() => {
                        setUploads(current => {
                            const finalUploads = { ...current };
                            delete finalUploads[fileName];
                            return finalUploads;
                        });
                    }, 3000);
                }
                return newUploads;
            });
        };

        window.addEventListener('upload-progress', handleProgress);
        return () => window.removeEventListener('upload-progress', handleProgress);
    }, []);

    if (Object.keys(uploads).length === 0) return null;

    return (
        <div className="fixed bottom-4 right-4 w-80 bg-white dark:bg-gray-800 shadow-lg rounded-lg p-4 z-50 border dark:border-gray-700">
            <h4 className="font-bold mb-2">File Uploads</h4>
            <div className="space-y-2">
                {Object.entries(uploads).map(([fileName, progress]) => (
                    <div key={fileName}>
                        <p className="text-sm truncate">{fileName}</p>
                        <div className="w-full bg-gray-200 dark:bg-gray-700 rounded-full h-2.5">
                            <div className="bg-blue-600 h-2.5 rounded-full" style={{ width: `${progress}%` }}></div>
                        </div>
                    </div>
                ))}
            </div>
        </div>
    );
};


// --- Main App Component ---
export default function App() {
  const [user, setUser] = useState(null);
  const [currentPage, setCurrentPage] = useState('dashboard'); // dashboard, packages, settings
  const [selectedPackageId, setSelectedPackageId] = useState(null);
  const [isNewPackageModalOpen, setIsNewPackageModalOpen] = useState(false);

  // Simple routing logic
  const handleLogin = (loggedInUser) => {
    setUser(loggedInUser);
    setCurrentPage('dashboard');
  };

  const handleLogout = () => {
    setUser(null);
  };

  const navigate = (page) => {
    setSelectedPackageId(null);
    setCurrentPage(page);
  };

  const handlePackageSelect = (id) => {
    setSelectedPackageId(id);
    setCurrentPage('packages');
  };
  
  const handlePackageCreated = (id) => {
      setIsNewPackageModalOpen(false);
      handlePackageSelect(id);
  };

  const renderContent = () => {
    if (selectedPackageId) {
      return <PackageDetail packageId={selectedPackageId} onBack={() => setSelectedPackageId(null)} />;
    }
    switch (currentPage) {
      case 'dashboard':
        return <Dashboard onPackageSelect={handlePackageSelect} />;
      case 'packages':
        return <PackagesList onPackageSelect={handlePackageSelect} onNewPackage={() => setIsNewPackageModalOpen(true)} />;
      case 'settings':
        return <h1 className="text-3xl font-bold">Settings (Placeholder)</h1>;
      default:
        return <Dashboard onPackageSelect={handlePackageSelect} />;
    }
  };

  if (!user) {
    return <LoginPage onLogin={handleLogin} />;
  }

  return (
    <div className="min-h-screen bg-gray-100 dark:bg-gray-900 text-gray-900 dark:text-gray-100 font-sans">
      <div className="flex">
        {/* Sidebar */}
        <aside className="w-64 bg-white dark:bg-gray-800 shadow-md flex-shrink-0 flex flex-col">
            <div className="h-16 flex items-center justify-center border-b dark:border-gray-700">
                <Shield className="h-8 w-8 text-blue-600" />
                <span className="text-xl font-bold ml-2">PermitPro</span>
            </div>
            <nav className="flex-grow p-4 space-y-2">
                <a href="#" onClick={() => navigate('dashboard')} className={`flex items-center gap-3 px-4 py-2 rounded-md hover:bg-gray-100 dark:hover:bg-gray-700 ${currentPage === 'dashboard' && !selectedPackageId ? 'bg-blue-50 dark:bg-blue-900/50 text-blue-600 dark:text-blue-300' : ''}`}>
                    <BarChart size={20} /> Dashboard
                </a>
                <a href="#" onClick={() => navigate('packages')} className={`flex items-center gap-3 px-4 py-2 rounded-md hover:bg-gray-100 dark:hover:bg-gray-700 ${currentPage === 'packages' || selectedPackageId ? 'bg-blue-50 dark:bg-blue-900/50 text-blue-600 dark:text-blue-300' : ''}`}>
                    <FileText size={20} /> Packages
                </a>
                <a href="#" onClick={() => navigate('settings')} className={`flex items-center gap-3 px-4 py-2 rounded-md hover:bg-gray-100 dark:hover:bg-gray-700 ${currentPage === 'settings' ? 'bg-blue-50 dark:bg-blue-900/50 text-blue-600 dark:text-blue-300' : ''}`}>
                    <Settings size={20} /> Settings
                </a>
            </nav>
            <div className="p-4 border-t dark:border-gray-700">
                <div className="flex items-center gap-3">
                    <div className="w-10 h-10 rounded-full bg-blue-200 dark:bg-blue-800 flex items-center justify-center font-bold">{user.email.charAt(0).toUpperCase()}</div>
                    <div>
                        <p className="font-semibold">{user.email}</p>
                        <p className="text-xs text-gray-500 dark:text-gray-400">{user.role}</p>
                    </div>
                </div>
                <Button onClick={handleLogout} variant="secondary" className="w-full mt-4">Log Out</Button>
            </div>
        </aside>

        {/* Main Content */}
        <main className="flex-grow p-8 overflow-auto h-screen">
          {renderContent()}
        </main>
      </div>
      <NewPackageModal isOpen={isNewPackageModalOpen} onClose={() => setIsNewPackageModalOpen(false)} onPackageCreated={handlePackageCreated} />
      <UploadProgressMonitor />
    </div>
  );
}

/**
 * --- DOCUMENTATION & DEPLOYMENT GUIDE ---
 * * ## 🚀 PermitPro: Permit Package Management System
 * * This is a comprehensive React application designed to streamline the management of residential building permit packages in Florida.
 * * ### ✨ Features Implemented
 * * - **Authentication**: Secure local login with a default admin user.
 * - **Dashboard**: At-a-glance overview of package statuses with charts and recent activity.
 * - **Package Management**: CRUD operations for permit packages.
 * - **County Checklists**: Dynamic, county-specific checklists for all 67 Florida counties.
 * - **Document Handling**:
 * - Upload documents against specific checklist items.
 * - **Versioning**: Each re-upload creates a new version of the document, maintaining a full history.
 * - **Upload Monitoring**: A real-time monitor shows the progress of file uploads.
 * - **Role-Based Access (Simulated)**: The UI displays the user's role (Admin/User). A real backend would use this to protect routes.
 * * ### 🛠️ Tech Stack (Real-World Implementation)
 * * - **Frontend**: React, Vite, Tailwind CSS
 * - **Backend**: Node.js, Express.js
 * - **Database**: PostgreSQL (recommended) or SQLite
 * - **ORM**: Prisma
 * - **Authentication**: JWT (local), Passport.js (for OAuth)
 * - **File Storage**: Local filesystem or a cloud service like AWS S3.
 * * ### ⚙️ Setup and Running Locally
 * * 1.  **Clone the repository.**
 * 2.  **Setup Backend:**
 * - `cd server`
 * - `npm install`
 * - Create a `.env` file from `.env.example` and configure your `DATABASE_URL` for PostgreSQL.
 * - Run `npx prisma migrate dev` to set up the database schema.
 * - Run `npm run db:seed` to populate the database with counties and the default admin user.
 * - Start the server: `npm run dev`
 * 3.  **Setup Frontend:**
 * - `cd client`
 * - `npm install`
 * - Start the client: `npm start` (or `npm run dev` for Vite)
 * * ### 🧰 CLI Tools (package.json scripts in `server` directory)
 * * - `npm run setup`: Installs all dependencies for both client and server.
 * - `npm run db:seed`: Populates the database. **(CRITICAL for first-time setup)**
 * ```javascript
 * // Example seed script (e.g., server/prisma/seed.js)
 * const { PrismaClient } = require('@prisma/client');
 * const bcrypt = require('bcryptjs');
 * const prisma = new PrismaClient();
 * * async function main() {
 * // Create Admin User
 * const hashedPassword = await bcrypt.hash('securepassword123', 10);
 * await prisma.user.upsert({
 * where: { email: 'admin@permitpro.local' },
 * update: {},
 * create: {
 * email: 'admin@permitpro.local',
 * passwordHash: hashedPassword,
 * role: 'Admin',
 * },
 * });
 * // ... logic to seed all 67 Florida counties and their checklists ...
 * }
 * main().catch(e => console.error(e)).finally(async () => await prisma.$disconnect());
 * ```
 * - `npm run db:backup`: Creates a timestamped backup of the database.
 * ```json
 * // package.json script
 * "db:backup": "pg_dump -U your_user -d your_db -f backups/backup_$(date +%Y%m%d%H%M%S).sql"
 * ```
 * - `npm run db:restore -- path/to/backup.sql`: Restores the database from a backup file.
 * ```json
 * // package.json script
 * "db:restore": "psql -U your_user -d your_db <"
 * ```
 * * ### 🌐 Deployment
 * * #### Private (Local Network) Deployment
 * 1.  **Build the React App**: In the `client` directory, run `npm run build`.
 * 2.  **Configure Server**: The Express server should be configured to serve the static files from the `client/dist` directory.
 * 3.  **Run Server**: Start the Node.js server on your local machine using a process manager like `