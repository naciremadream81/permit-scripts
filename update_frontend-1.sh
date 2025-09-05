#!/usr/bin/env bash
set -euo pipefail

# === Config ===
WEB_DIR="apps/web"
DOCS_DIR="docs"
TS=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR="backups/web-$TS"
NO_INSTALL="${NO_INSTALL:-0}"    # set NO_INSTALL=1 to skip npm install/ci
QUIET="${QUIET:-0}"              # set QUIET=1 for less chatter

log() { [ "$QUIET" = "1" ] || echo -e "$@"; }

# === Sanity checks ===
if [ ! -d "$WEB_DIR" ]; then
  echo "ERROR: $WEB_DIR not found. Run this at your repo root."
  exit 1
fi
if [ ! -f "package.json" ]; then
  echo "ERROR: package.json (root) not found. Run this at your repo root."
  exit 1
fi

# === Backup existing web dir ===
mkdir -p "$BACKUP_DIR"
rsync -a --delete "$WEB_DIR"/ "$BACKUP_DIR"/
log "📦 Backup of $WEB_DIR → $BACKUP_DIR"

# === Ensure root workspaces + lock ===
# add workspaces if missing
if ! grep -q '"workspaces"' package.json; then
  log "🛠  Adding workspaces to root package.json"
  node - <<'NODE'
const fs=require('fs');const p=JSON.parse(fs.readFileSync('package.json','utf8'));
p.private = true;
p.workspaces = p.workspaces || ["apps/*","packages/*"];
p.scripts = Object.assign({},
  { "ci:all":"npm ci --workspaces", "build":"npm -w apps/api run build && npm -w apps/web run build" },
  p.scripts||{}
);
fs.writeFileSync('package.json', JSON.stringify(p,null,2));
NODE
fi
# root lockfile (no deps needed)
if [ ! -f package-lock.json ]; then
  log "🔒 Generating root package-lock.json"
  npm install --package-lock-only >/dev/null 2>&1 || true
fi

# === Create/overwrite apps/web ===
rm -rf "$WEB_DIR"/*
mkdir -p "$WEB_DIR"/{src/{components,hooks,lib,routes},__tests__}

# package.json
cat > "$WEB_DIR/package.json" <<'JSON'
{
  "name": "permit-web",
  "private": true,
  "version": "1.1.0",
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview --host 0.0.0.0 --port 5173",
    "test": "vitest run",
    "test:ui": "vitest"
  },
  "dependencies": {
    "@emotion/react": "^11.13.0",
    "@emotion/styled": "^11.13.0",
    "@mui/icons-material": "^6.0.0",
    "@mui/material": "^6.0.0",
    "@mui/x-data-grid": "^7.14.0",
    "@tanstack/react-query": "^5.85.0",
    "react": "^19.0.0",
    "react-dom": "^19.0.0",
    "react-pdf": "^10.1.0",
    "react-router-dom": "^7.8.0",
    "zod": "^3.23.8"
  },
  "devDependencies": {
    "@testing-library/jest-dom": "^6.6.3",
    "@testing-library/react": "^16.0.0",
    "@types/node": "^20.14.9",
    "@types/react": "^18.3.11",
    "@types/react-dom": "^18.3.0",
    "msw": "^2.4.11",
    "pdfjs-dist": "^5.10.215",
    "typescript": "^5.5.4",
    "vite": "^7.1.0",
    "vitest": "^2.0.5",
    "@vitejs/plugin-react": "^4.3.1"
  }
}
JSON

# tsconfig.json
cat > "$WEB_DIR/tsconfig.json" <<'JSON'
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["ES2022", "DOM"],
    "module": "ESNext",
    "jsx": "react-jsx",
    "moduleResolution": "Bundler",
    "strict": true,
    "resolveJsonModule": true,
    "isolatedModules": true,
    "noEmit": true,
    "skipLibCheck": true
  },
  "include": ["src", "__tests__"]
}
JSON

# vite config
cat > "$WEB_DIR/vite.config.ts" <<'TS'
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  server: {
    host: true,
    port: 5173,
    proxy: {
      '/api': 'http://localhost:8080',
      '/socket.io': 'http://localhost:8080'
    }
  },
  build: { sourcemap: true }
});
TS

# index.html
cat > "$WEB_DIR/index.html" <<'HTML'
<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>Permit Manager</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
HTML

# src/lib
cat > "$WEB_DIR/src/lib/theme.ts" <<'TS'
import { createTheme } from '@mui/material/styles';
export const theme = createTheme({
  palette: { mode: 'light', primary: { main: '#0B6BCB' }, secondary: { main: '#22A699' }, background: { default: '#F7F9FC' } },
  shape: { borderRadius: 10 },
  components: { MuiButton: { defaultProps: { variant: 'contained' } }, MuiTextField: { defaultProps: { size: 'small' } } }
});
TS

cat > "$WEB_DIR/src/lib/types.ts" <<'TS'
export type Role = 'ADMIN' | 'USER';
export type PackageStatus = 'DRAFT'|'IN_REVIEW'|'SUBMITTED'|'APPROVED'|'REJECTED'|'CLOSED';
export interface County { id: number; name: string; }
export interface PermitType { id: number; code: string; label: string; }
export interface Customer { id: string; name: string; email?: string; phone?: string; }
export interface SiteAddress { id: string; address1: string; city: string; countyId: number; }
export interface PermitPackage {
  id: string; status: PackageStatus; number?: string | null;
  customer: Customer; site: SiteAddress; permitType: PermitType;
  dueDate?: string | null; updatedAt: string;
}
TS

cat > "$WEB_DIR/src/lib/api.ts" <<'TS'
import { z } from 'zod';
const API = import.meta.env.VITE_API_BASE_URL ?? '/api';

async function http<T>(url: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${API}${url}`, { credentials: 'include', headers: { 'Content-Type': 'application/json', ...(init?.headers||{}) }, ...init });
  if (!res.ok) { const text = await res.text(); throw new Error(text || `HTTP ${res.status}`); }
  return res.json() as Promise<T>;
}
export const schemas = {
  packageList: z.array(z.object({
    id: z.string(), status: z.string(), updatedAt: z.string(),
    number: z.string().nullable().optional(),
    customer: z.object({ id: z.string(), name: z.string() }),
    site: z.object({ id: z.string(), address1: z.string(), city: z.string(), countyId: z.number() }),
    permitType: z.object({ id: z.number(), label: z.string(), code: z.string() })
  }))
};
export const api = {
  me: () => http('/auth/me'),
  login: (email: string, password: string) => http('/auth/login', { method: 'POST', body: JSON.stringify({ email, password }) }),
  listPackages: (q: string, status: string) => http(`/packages?q=${encodeURIComponent(q)}&status=${encodeURIComponent(status)}`),
  getPackage: (id: string) => http(`/packages/${id}`),
  setStatus: (id: string, status: string) => http(`/packages/${id}/status`, { method: 'PATCH', body: JSON.stringify({ status }) }),
  importChecklist: (payload: unknown) => http('/admin/checklists/import', { method: 'POST', body: JSON.stringify(payload) })
};
TS

cat > "$WEB_DIR/src/lib/queryClient.ts" <<'TS'
import { QueryClient } from '@tanstack/react-query';
export const queryClient = new QueryClient({
  defaultOptions: {
    queries: { staleTime: 60000, gcTime: 300000, retry: 2, refetchOnWindowFocus: false },
    mutations: { retry: 1 }
  }
});
TS

# components
cat > "$WEB_DIR/src/components/AppShell.tsx" <<'TSX'
import { PropsWithChildren } from 'react';
import { AppBar, Toolbar, Typography, Box, Container, IconButton } from '@mui/material';
import LogoutIcon from '@mui/icons-material/Logout';
import { useNavigate } from 'react-router-dom';

export default function AppShell({ children }: PropsWithChildren) {
  const nav = useNavigate();
  return (
    <Box sx={{ display:'flex', minHeight:'100vh', bgcolor:'background.default' }}>
      <AppBar elevation={0} color="inherit" position="sticky" sx={{ borderBottom: '1px solid #e0e0e0' }}>
        <Toolbar>
          <Typography variant="h6" sx={{ flex:1 }}>Permit Manager</Typography>
          <IconButton aria-label="logout" onClick={()=>{ fetch('/api/auth/logout',{method:'POST',credentials:'include'}).then(()=>nav('/login')); }}>
            <LogoutIcon/>
          </IconButton>
        </Toolbar>
      </AppBar>
      <Container maxWidth="lg" sx={{ py:3 }}>{children}</Container>
    </Box>
  );
}
TSX

cat > "$WEB_DIR/src/components/PdfPreview.tsx" <<'TSX'
import { Box, CircularProgress } from '@mui/material';
import { Document, Page } from 'react-pdf';
export default function PdfPreview({ fileUrl }: { fileUrl: string }) {
  return (
    <Box sx={{ border:'1px solid #e0e0e0', borderRadius:1, overflow:'hidden', bgcolor:'white' }}>
      <Document file={fileUrl} loading={<Box sx={{ p:4, textAlign:'center' }}><CircularProgress/></Box>}>
        <Page pageNumber={1} width={800}/>
      </Document>
    </Box>
  );
}
TSX

cat > "$WEB_DIR/src/components/SignaturePad.tsx" <<'TSX'
import { useRef, useState } from 'react';
export default function SignaturePad({ onChange }:{ onChange:(pngBase64:string)=>void }) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const [drawing,setDrawing] = useState(false);
  const getPoint = (e: React.MouseEvent<HTMLCanvasElement>) => {
    const rect = canvasRef.current!.getBoundingClientRect();
    return { x: e.clientX - rect.left, y: e.clientY - rect.top };
  };
  const onDown = (e: React.MouseEvent<HTMLCanvasElement>) => { setDrawing(true); const {x,y}=getPoint(e); const ctx=canvasRef.current!.getContext('2d')!; ctx.beginPath(); ctx.moveTo(x,y); };
  const onMove = (e: React.MouseEvent<HTMLCanvasElement>) => { if(!drawing) return; const {x,y}=getPoint(e); const ctx=canvasRef.current!.getContext('2d')!; ctx.lineWidth=2; ctx.lineCap='round'; ctx.lineTo(x,y); ctx.stroke(); };
  const onUp = () => { setDrawing(false); const data = canvasRef.current!.toDataURL('image/png').split(',')[1]; onChange(data); };
  return <canvas ref={canvasRef} width={600} height={200} onMouseDown={onDown} onMouseMove={onMove} onMouseUp={onUp}
    style={{ border:'1px dashed #bbb', background:'#fff', width:'100%', maxWidth:600 }}/>;
}
TSX

# hooks
cat > "$WEB_DIR/src/hooks/useAuth.ts" <<'TS'
import { useQuery } from '@tanstack/react-query';
import { api } from '../lib/api';
export function useAuth() {
  const q = useQuery({ queryKey: ['me'], queryFn: api.me });
  return { user: q.data, loading: q.isLoading };
}
TS

# routes
cat > "$WEB_DIR/src/routes/Login.tsx" <<'TSX'
import { useState } from 'react';
import { Box, Paper, TextField, Button, Typography, Alert } from '@mui/material';
import { useNavigate } from 'react-router-dom';
import { api } from '../lib/api';
export default function Login() {
  const [email,setEmail]=useState('admin@local');
  const [password,setPassword]=useState('admin123!');
  const [err,setErr]=useState<string|null>(null);
  const nav = useNavigate();
  return (
    <Box sx={{ display:'grid', placeItems:'center', minHeight:'100dvh', bgcolor:'background.default' }}>
      <Paper sx={{ p:4, width:420 }}>
        <Typography variant="h6" gutterBottom>Sign in</Typography>
        {err && <Alert severity="error" sx={{ mb:2 }}>{err}</Alert>}
        <TextField label="Email" fullWidth sx={{ mb:2 }} value={email} onChange={e=>setEmail(e.target.value)} />
        <TextField label="Password" type="password" fullWidth sx={{ mb:3 }} value={password} onChange={e=>setPassword(e.target.value)} />
        <Button fullWidth onClick={async()=>{ try{ await api.login(email,password); nav('/'); } catch(e:any){ setErr(e.message);} }}>Continue</Button>
      </Paper>
    </Box>
  );
}
TSX

cat > "$WEB_DIR/src/routes/Dashboard.tsx" <<'TSX'
import { Grid, Paper, Typography } from '@mui/material';
export default function Dashboard() {
  return (
    <Grid container spacing={2}>
      <Grid item xs={12} md={6}><Paper sx={{ p:2 }}>
        <Typography variant="subtitle1">My Queue</Typography>
        <Typography color="text.secondary">Quick snapshot (coming soon)</Typography>
      </Paper></Grid>
      <Grid item xs={12} md={6}><Paper sx={{ p:2 }}>
        <Typography variant="subtitle1">Upcoming Deadlines</Typography>
        <Typography color="text.secondary">Calendar view (coming soon)</Typography>
      </Paper></Grid>
    </Grid>
  );
}
TSX

cat > "$WEB_DIR/src/routes/Packages.tsx" <<'TSX'
import { useQuery } from '@tanstack/react-query';
import { api, schemas } from '../lib/api';
import { Paper, Stack, TextField, MenuItem, Button, Box } from '@mui/material';
import { DataGrid, GridColDef } from '@mui/x-data-grid';
import { useMemo, useState } from 'react';

const columns: GridColDef[] = [
  { field: 'customer', headerName: 'Customer', flex:1, valueGetter: (v, row:any) => row.customer.name },
  { field: 'address', headerName: 'Address', flex:1.5, valueGetter: (v, row:any) => `${row.site.address1}, ${row.site.city}` },
  { field: 'type', headerName: 'Type', width:140, valueGetter: (v, row:any) => row.permitType.label },
  { field: 'status', headerName: 'Status', width:140 },
  { field: 'updatedAt', headerName: 'Updated', width:180, valueGetter: (v, row:any) => new Date(row.updatedAt).toLocaleString() }
];

export default function Packages() {
  const [q,setQ]=useState(''); const [status,setStatus]=useState('');
  const { data, isLoading, refetch } = useQuery({
    queryKey:['packages',q,status],
    queryFn: async ()=> schemas.packageList.parse(await api.listPackages(q,status))
  });
  const rows = useMemo(()=> (data??[]).map(p=>({ id:p.id, ...p })), [data]);
  return (
    <Paper sx={{ p:2 }}>
      <Stack direction="row" spacing={1} sx={{ mb:1 }}>
        <TextField size="small" label="Search name or address" value={q} onChange={e=>setQ(e.target.value)} />
        <TextField select size="small" label="Status" value={status} onChange={e=>setStatus(e.target.value)}>
          <MenuItem value="">All</MenuItem>
          {['DRAFT','IN_REVIEW','SUBMITTED','APPROVED','REJECTED','CLOSED'].map(s=><MenuItem key={s} value={s}>{s}</MenuItem>)}
        </TextField>
        <Button onClick={()=>refetch()}>Apply</Button>
      </Stack>
      <Box sx={{ height:560 }}>
        <DataGrid rows={rows} columns={columns} disableRowSelectionOnClick onRowClick={({id})=>location.assign(`/packages/${id}`)}
          pagination pageSizeOptions={[25,50,100]} loading={isLoading}/>
      </Box>
    </Paper>
  );
}
TSX

cat > "$WEB_DIR/src/routes/PackageDetail.tsx" <<'TSX'
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { api } from '../lib/api';
import { useParams } from 'react-router-dom';
import { Box, Chip, Grid, Paper, Stack, Tab, Tabs, Typography, Button, Checkbox, List, ListItem, ListItemText } from '@mui/material';
import { useState } from 'react';
import PdfPreview from '../components/PdfPreview';

export default function PackageDetail() {
  const { id='' } = useParams();
  const qc = useQueryClient();
  const [tab,setTab]=useState(0);
  const { data } = useQuery({ queryKey:['package',id], queryFn: ()=> api.getPackage(id) });

  const setStatus = useMutation({ mutationFn: (s:string)=>api.setStatus(id,s), onSuccess:()=>qc.invalidateQueries({queryKey:['package',id]}) });

  if (!data) return null;
  return (
    <Stack spacing={2}>
      <Paper sx={{ p:2 }}>
        <Stack direction="row" justifyContent="space-between" alignItems="center">
          <Box>
            <Typography variant="h6">{data.customer?.name}</Typography>
            <Typography color="text.secondary">{data.site?.address1}, {data.site?.city}</Typography>
          </Box>
          <Stack direction="row" spacing={1} alignItems="center">
            <Chip label={data.permitType?.label}/>
            <Chip color="primary" label={data.status}/>
            <Button onClick={()=>setStatus.mutate('SUBMITTED')}>Mark Submitted</Button>
          </Stack>
        </Stack>
      </Paper>
      <Paper>
        <Tabs value={tab} onChange={(_,v)=>setTab(v)} variant="scrollable">
          <Tab label="Checklist"/><Tab label="PDFs"/><Tab label="Attachments"/><Tab label="Activity"/>
        </Tabs>
        {tab===0 && (
          <Box sx={{ p:2 }}>
            <List dense>
              {data.checklistItems?.sort((a:any,b:any)=>a.order-b.order).map((c:any)=>(
                <ListItem key={c.id} secondaryAction={<Checkbox checked={c.completed}/>}>
                  <ListItemText primary={c.label} secondary={c.required?'Required':'Optional'}/>
                </ListItem>
              ))}
            </List>
          </Box>
        )}
        {tab===1 && (
          <Box sx={{ p:2 }}>
            {data.filledPdfs?.length
              ? <PdfPreview fileUrl={`/api/files?path=${encodeURIComponent(data.filledPdfs[0].filePath)}`}/>
              : <Typography color="text.secondary">No filled PDFs yet.</Typography>}
          </Box>
        )}
        {tab===2 && (
          <Box sx={{ p:2 }}>
            {data.documents?.length ? (
              <Grid container spacing={2}>
                {data.documents.map((d:any)=>(
                  <Grid key={d.id} item xs={12} md={6} lg={4}>
                    <Paper sx={{ p:1.5 }}>
                      <Typography variant="body2">{d.name}</Typography>
                      <Button size="small" href={`/api/files?path=${encodeURIComponent(d.filePath)}`} target="_blank">Open</Button>
                    </Paper>
                  </Grid>
                ))}
              </Grid>
            ) : <Typography color="text.secondary">No attachments.</Typography>}
          </Box>
        )}
        {tab===3 && <Box sx={{ p:2 }}><Typography color="text.secondary">Audit log UI coming soon.</Typography></Box>}
      </Paper>
    </Stack>
  );
}
TSX

cat > "$WEB_DIR/src/routes/AdminChecklists.tsx" <<'TSX'
import { useState } from 'react';
import { api } from '../lib/api';
import { Paper, Stack, TextField, Button, Alert } from '@mui/material';
export default function AdminChecklists() {
  const [json,setJson]=useState(''); const [ok,setOk]=useState<string|null>(null);
  return (
    <Paper sx={{ p:2 }}>
      <Stack spacing={1}>
        {ok && <Alert severity="success">{ok}</Alert>}
        <TextField label="Checklist JSON" multiline minRows={14} value={json} onChange={e=>setJson(e.target.value)}/>
        <Stack direction="row" spacing={1}>
          <Button onClick={async()=>{ const payload=JSON.parse(json); await api.importChecklist(payload); setOk('Imported ✔'); }}>Import</Button>
          <Button variant="outlined" onClick={()=>setJson('')}>Clear</Button>
        </Stack>
      </Stack>
    </Paper>
  );
}
TSX

cat > "$WEB_DIR/src/routes/PdfMapper.tsx" <<'TSX'
import { Paper, Typography } from '@mui/material';
export default function PdfMapper() {
  return (
    <Paper sx={{ p:2 }}>
      <Typography variant="h6">PDF Field Mapper</Typography>
      <Typography color="text.secondary">Admin UI for mapping PDF fields to data keys will live here.</Typography>
    </Paper>
  );
}
TSX

# App + main
cat > "$WEB_DIR/src/App.tsx" <<'TSX'
import { Outlet, Navigate, useLocation } from 'react-router-dom';
import AppShell from './components/AppShell';
import { useAuth } from './hooks/useAuth';

export default function App() {
  const { user, loading } = useAuth();
  const loc = useLocation();
  if (loading) return null;
  if (!user || (user as any).anonymous) return <Navigate to="/login" state={{ from: loc.pathname }} replace />;
  return <AppShell><Outlet/></AppShell>;
}
TSX

cat > "$WEB_DIR/src/main.tsx" <<'TSX'
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { createBrowserRouter, RouterProvider } from 'react-router-dom';
import { ThemeProvider, CssBaseline } from '@mui/material';
import { QueryClientProvider } from '@tanstack/react-query';
import { theme } from './lib/theme';
import { queryClient } from './lib/queryClient';
import App from './App';
import Login from './routes/Login';
import Dashboard from './routes/Dashboard';
import Packages from './routes/Packages';
import PackageDetail from './routes/PackageDetail';
import AdminChecklists from './routes/AdminChecklists';
import PdfMapper from './routes/PdfMapper';

const router = createBrowserRouter([
  { path: '/login', element: <Login/> },
  { path: '/', element: <App/>, children: [
      { index: true, element: <Dashboard/> },
      { path: 'packages', element: <Packages/> },
      { path: 'packages/:id', element: <PackageDetail/> },
      { path: 'admin/checklists', element: <AdminChecklists/> },
      { path: 'templates/:id/map', element: <PdfMapper/> }
  ]}
]);

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <ThemeProvider theme={theme}>
      <CssBaseline/>
      <QueryClientProvider client={queryClient}>
        <RouterProvider router={router}/>
      </QueryClientProvider>
    </ThemeProvider>
  </StrictMode>
);
TSX

# tests
cat > "$WEB_DIR/__tests__/Packages.test.tsx" <<'TSX'
import { describe, it, expect } from 'vitest';
import { render, screen } from '@testing-library/react';
import { QueryClientProvider } from '@tanstack/react-query';
import { queryClient } from '../src/lib/queryClient';
import Packages from '../src/routes/Packages';

describe('Packages page', () => {
  it('renders search controls', () => {
    render(<QueryClientProvider client={queryClient}><Packages/></QueryClientProvider>);
    expect(screen.getByLabelText(/Search name or address/i)).toBeTruthy();
  });
});
TSX

cat > "$WEB_DIR/__tests__/PackageDetail.test.tsx" <<'TSX'
import { describe, it, expect } from 'vitest';
import { render } from '@testing-library/react';
import PackageDetail from '../src/routes/PackageDetail';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { QueryClientProvider } from '@tanstack/react-query';
import { queryClient } from '../src/lib/queryClient';

describe('PackageDetail skeleton', () => {
  it('mounts without data crash (placeholder)', () => {
    render(
      <QueryClientProvider client={queryClient}>
        <MemoryRouter initialEntries={['/packages/123']}>
          <Routes><Route path="/packages/:id" element={<PackageDetail/>}/></Routes>
        </MemoryRouter>
      </QueryClientProvider>
    );
    expect(true).toBe(true);
  });
});
TSX

# === Lockfile generation and install ===
pushd "$WEB_DIR" >/dev/null
if [ ! -f package-lock.json ]; then
  log "🔒 Generating $WEB_DIR/package-lock.json"
  npm install --package-lock-only >/dev/null 2>&1 || true
fi
[ "$NO_INSTALL" = "1" ] || { log "📥 npm ci in $WEB_DIR"; npm ci --no-audit --no-fund; }
popd >/dev/null

log "✅ Frontend updated. Backup at $BACKUP_DIR"
log "Next:"
log "  1) cd $WEB_DIR && npm run dev    # dev server"
log "  2) cd $WEB_DIR && npm run build  # prod build"