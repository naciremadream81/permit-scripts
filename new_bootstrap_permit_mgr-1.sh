#!/usr/bin/env bash
# bootstrap_permit_mgr_v2.sh
# One-shot scaffold for Permit Package Manager (MVP + checklist + attachments + ZIP export).

set -euo pipefail

APP_DIR="${PWD}/permit-pkgs"
API_DIR="${APP_DIR}/api"
WEB_DIR="${APP_DIR}/web"
DATA_DIR="${APP_DIR}/data/files"
BACKUP_DIR="${APP_DIR}/backups"

echo "📁 Creating project at: ${APP_DIR}"
mkdir -p "$API_DIR" "$WEB_DIR" "$DATA_DIR" "$BACKUP_DIR"

# -----------------------------
# Root files
# -----------------------------
cat > "${APP_DIR}/.env" <<'EOF'
POSTGRES_USER=permit
POSTGRES_PASSWORD=supersecret
POSTGRES_DB=permitdb
JWT_SECRET=change_me_now
FILE_ROOT=/data
NODE_ENV=production
EOF

cat > "${APP_DIR}/docker-compose.yml" <<'EOF'
services:
  db:
    image: postgres:17-alpine
    environment:
      POSTGRES_USER: ${POSTGRES_USER}
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: ${POSTGRES_DB}
    volumes:
      - ./data/db:/var/lib/postgresql/data
    ports: ["5432:5432"]
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${POSTGRES_USER}"]
      interval: 10s
      timeout: 5s
      retries: 5

  api:
    build: ./api
    env_file: .env
    volumes:
      - ./data/files:${FILE_ROOT}
    depends_on:
      - db
    ports: ["8080:8080"]

  web:
    build: ./web
    depends_on:
      - api
    ports: ["5173:80"]
EOF

# -----------------------------
# API
# -----------------------------
cat > "${API_DIR}/package.json" <<'EOF'
{
  "name": "permit-api",
  "private": true,
  "type": "module",
  "scripts": {
    "start": "node dist/main.js",
    "build": "tsc -p tsconfig.json",
    "dev": "tsx watch src/main.ts",
    "migrate:deploy": "prisma migrate deploy",
    "seed": "node dist/seed-admin.js"
  },
  "dependencies": {
    "@prisma/client": "^6.0.0",
    "archiver": "^6.0.1",
    "bcrypt": "^5.1.1",
    "cookie-parser": "^1.4.6",
    "cors": "^2.8.5",
    "dotenv": "^16.4.5",
    "express": "^5.0.0",
    "helmet": "^7.1.0",
    "multer": "^1.4.5-lts.1",
    "zod": "^3.23.8"
  },
  "devDependencies": {
    "@types/bcrypt": "^5.0.0",
    "@types/express": "^4.17.21",
    "@types/multer": "^1.4.11",
    "prisma": "^6.0.0",
    "ts-node": "^10.9.2",
    "tslib": "^2.6.3",
    "tsx": "^4.19.1",
    "typescript": "^5.5.4"
  }
}
EOF

cat > "${API_DIR}/tsconfig.json" <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "outDir": "dist",
    "rootDir": "src",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true
  },
  "include": ["src", "seed-admin.ts"]
}
EOF

cat > "${API_DIR}/Dockerfile" <<'EOF'
FROM node:22-alpine AS deps
WORKDIR /app
COPY package*.json ./
RUN npm ci

FROM node:22-alpine AS build
WORKDIR /app
COPY --from=deps /app/node_modules node_modules
COPY . .
RUN npm run build

FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production
COPY --from=deps /app/node_modules node_modules
COPY --from=build /app/dist dist
COPY prisma prisma
EXPOSE 8080
CMD ["node", "dist/main.js"]
EOF

mkdir -p "${API_DIR}/prisma"
cat > "${API_DIR}/prisma/schema.prisma" <<'EOF'
generator client { provider = "prisma-client-js" }
datasource db { provider = "postgresql"; url = env("DATABASE_URL") }

enum Role { Admin User }
enum PackageStatus { Draft DataCollected FormsFilled ReadyToSubmit Submitted Approved Rejected }
enum AttachmentKind { Photo Doc Note }
enum ChecklistStatus { Pending InProgress Blocked Done }

model User {
  id           String   @id @default(uuid())
  email        String   @unique
  passwordHash String
  role         Role
  name         String
  active       Boolean  @default(true)
  createdAt    DateTime @default(now())
  audit        AuditLog[]
}

model Customer {
  id             String   @id @default(uuid())
  name           String
  email          String?
  phone          String?
  billingAddress Json?
  createdAt      DateTime @default(now())
  properties     Property[]
  packages       PermitPackage[]
}

model Contractor {
  id            String   @id @default(uuid())
  companyName   String
  contactName   String?
  email         String?
  phone         String?
  licenseNumber String?
  trade         String
  createdAt     DateTime  @default(now())
  packages      PackageContractor[]
}

model Property {
  id           String   @id @default(uuid())
  customerId   String
  address      Json
  jurisdiction String
  parcelApn    String?
  zoning       String?
  yearBuilt    Int?
  lotSizeSqft  Int?
  notes        String?
  customer     Customer @relation(fields: [customerId], references: [id])
  packages     PermitPackage[]
}

model PermitPackage {
  id           String   @id @default(uuid())
  customerId   String
  propertyId   String
  title        String
  jurisdiction String
  status       PackageStatus @default(Draft)
  dueDate      DateTime?
  createdBy    String
  createdAt    DateTime @default(now())
  updatedAt    DateTime @updatedAt
  customer     Customer @relation(fields: [customerId], references: [id])
  property     Property  @relation(fields: [propertyId], references: [id])
  contractors  PackageContractor[]
  statuses     StatusHistory[]
  attachments  Attachment[]
  checklist    PackageChecklistItem[]
}

model PackageContractor {
  id           String   @id @default(uuid())
  packageId    String
  contractorId String
  role         String
  isPrimary    Boolean  @default(false)
  package      PermitPackage @relation(fields: [packageId], references: [id])
  contractor   Contractor    @relation(fields: [contractorId], references: [id])

  @@index([packageId, role])
  @@index([contractorId])
}

model StatusHistory {
  id        String   @id @default(uuid())
  packageId String
  status    PackageStatus
  note      String?
  changedBy String
  changedAt DateTime @default(now())
  package   PermitPackage @relation(fields: [packageId], references: [id])

  @@index([packageId, status])
}

model Attachment {
  id         String   @id @default(uuid())
  packageId  String
  kind       AttachmentKind
  filePath   String
  filename   String
  checksum   String
  uploadedBy String
  uploadedAt DateTime @default(now())
  package    PermitPackage @relation(fields: [packageId], references: [id])

  @@index([packageId])
}

model PackageChecklistItem {
  id         String          @id @default(uuid())
  packageId  String
  title      String
  description String?
  status     ChecklistStatus @default(Pending)
  required   Boolean         @default(true)
  assigneeId String?
  dueDate    DateTime?
  order      Int             @default(0)
  notes      String?
  createdAt  DateTime        @default(now())
  updatedAt  DateTime        @updatedAt

  package    PermitPackage   @relation(fields: [packageId], references: [id])
  assignee   User?           @relation(fields: [assigneeId], references: [id])

  @@index([packageId, order])
}

model AuditLog {
  id        String   @id @default(uuid())
  actorId   String
  action    String
  entity    String
  entityId  String?
  meta      Json?
  createdAt DateTime @default(now())
  actor     User?    @relation(fields: [actorId], references: [id])
}
EOF

mkdir -p "${API_DIR}/src"
cat > "${API_DIR}/src/main.ts" <<'EOF'
import 'dotenv/config';
import express from 'express';
import helmet from 'helmet';
import cors from 'cors';
import cookieParser from 'cookie-parser';
import multer from 'multer';
import path, { join } from 'path';
import crypto from 'crypto';
import fs from 'fs';
import { promises as fsp } from 'fs';
import archiver from 'archiver';
import { PrismaClient, PackageStatus } from '@prisma/client';

const app = express();
const prisma = new PrismaClient();
const upload = multer({ dest: '/tmp', limits: { fileSize: 25 * 1024 * 1024 }});

app.use(helmet());
app.use(cors({ origin: true, credentials: true }));
app.use(express.json({ limit: '10mb' }));
app.use(cookieParser());

const FILE_ROOT = process.env.FILE_ROOT || '/data';
const ensureDir = async (p:string)=> fsp.mkdir(p, { recursive: true });

// health
app.get('/health', (_req, res) => res.json({ ok: true }));

// dev login stub
app.post('/auth/login', async (_req, res) => res.json({ token: "dev-token" }));

// customers
app.get('/customers', async (_req, res) => {
  const list = await prisma.customer.findMany({ orderBy: { createdAt: 'desc' }});
  res.json(list);
});
app.post('/customers', async (req, res) => res.json(await prisma.customer.create({ data: req.body })));

// properties
app.post('/properties', async (req, res) => res.json(await prisma.property.create({ data: req.body })));

// contractors
app.post('/contractors', async (req, res) => res.json(await prisma.contractor.create({ data: req.body })));

// packages list
app.get('/packages', async (req, res) => {
  const { q, status, page = '1', limit = '50' } = req.query as any;
  const where:any = {};
  if (status) where.status = status;
  if (q) where.OR = [
    { title: { contains: q, mode: 'insensitive' } },
    { jurisdiction: { contains: q, mode: 'insensitive' } }
  ];
  const skip = (Number(page)-1) * Number(limit);
  const [items, total] = await Promise.all([
    prisma.permitPackage.findMany({
      where, skip, take: Number(limit),
      orderBy: { createdAt: 'desc' },
      include: { customer: true }
    }),
    prisma.permitPackage.count({ where })
  ]);
  res.json({ items, total });
});

// package detail
app.get('/packages/:id', async (req, res) => {
  const p = await prisma.permitPackage.findUnique({
    where: { id: req.params.id },
    include: {
      customer: true, property: true, attachments: true,
      statuses: true,
      checklist: { orderBy: [{ order: 'asc' }, { createdAt: 'asc' }] }
    }
  });
  if (!p) return res.status(404).json({ error: 'Not found' });
  res.json(p);
});

// create package (seeds checklist)
app.post('/packages', async (req, res) => {
  const { customerId, propertyId, title, jurisdiction, dueDate, createdBy } = req.body;
  const pkg = await prisma.permitPackage.create({
    data: { customerId, propertyId, title, jurisdiction, dueDate, createdBy }
  });
  await prisma.packageChecklistItem.createMany({
    data: [
      { packageId: pkg.id, order: 1, title: 'Customer Info Collected', required: true },
      { packageId: pkg.id, order: 2, title: 'Contractor Info Collected', required: true },
      { packageId: pkg.id, order: 3, title: 'Property Details Entered', required: true },
      { packageId: pkg.id, order: 4, title: 'All Supporting Docs Uploaded', required: true },
      { packageId: pkg.id, order: 5, title: 'Internal Review Complete', required: true },
    ]
  });
  res.json(pkg);
});

// status change (gated)
app.post('/packages/:id/status', async (req, res) => {
  const id = req.params.id;
  const { status, note } = req.body as { status: PackageStatus, note?: string };
  if (status === 'ReadyToSubmit') {
    const requiredOpen = await prisma.packageChecklistItem.count({
      where: { packageId: id, required: true, NOT: { status: 'Done' } }
    });
    if (requiredOpen > 0) return res.status(400).json({ error: 'Complete all required checklist items first' });
  }
  const up = await prisma.permitPackage.update({ where: { id }, data: { status }});
  await prisma.statusHistory.create({ data: { packageId: id, status, note, changedBy: 'system' }});
  res.json(up);
});

// checklist CRUD
app.get('/packages/:pkgId/checklist', async (req, res) => {
  const items = await prisma.packageChecklistItem.findMany({
    where: { packageId: req.params.pkgId },
    orderBy: [{ order: 'asc' }, { createdAt: 'asc' }]
  });
  res.json(items);
});
app.post('/packages/:pkgId/checklist', async (req, res) => {
  const pkgId = req.params.pkgId;
  const count = await prisma.packageChecklistItem.count({ where: { packageId: pkgId }});
  const item = await prisma.packageChecklistItem.create({
    data: { packageId: pkgId, order: count, title: req.body.title ?? 'New Item', required: req.body.required ?? true }
  });
  res.json(item);
});
app.put('/packages/:pkgId/checklist/:id', async (req, res) => {
  const it = await prisma.packageChecklistItem.update({ where: { id: req.params.id }, data: req.body });
  res.json(it);
});
app.delete('/packages/:pkgId/checklist/:id', async (req, res) => {
  await prisma.packageChecklistItem.delete({ where: { id: req.params.id }});
  res.json({ ok: true });
});

// attachments upload/download
app.post('/packages/:id/attachments', upload.single('file'), async (req, res) => {
  const pkgId = req.params.id;
  if (!req.file) return res.status(400).json({ error: 'file required' });
  const dir = path.join(FILE_ROOT, 'packages', pkgId, 'attachments');
  await ensureDir(dir);
  const safe = req.file.originalname.replace(/[^a-zA-Z0-9._-]/g, '_');
  const dest = path.join(dir, `${crypto.randomUUID()}-${safe}`);
  await fsp.rename(req.file.path, dest);
  const buf = await fsp.readFile(dest);
  const checksum = crypto.createHash('sha256').update(buf).digest('hex');
  const rec = await prisma.attachment.create({
    data: { packageId: pkgId, kind: 'Doc', filePath: dest, filename: safe, checksum, uploadedBy: 'system' }
  });
  res.json(rec);
});
app.get('/files/:attachmentId', async (req, res) => {
  const a = await prisma.attachment.findUnique({ where: { id: req.params.attachmentId }});
  if (!a) return res.status(404).json({ error: 'Not found' });
  res.setHeader('Content-Type', 'application/octet-stream');
  res.setHeader('Content-Disposition', `attachment; filename="${a.filename}"`);
  fs.createReadStream(a.filePath).pipe(res);
});

// --- ZIP utils & helper ---
function safeName(s: string) { return (s || 'package').replace(/[^a-zA-Z0-9._-]/g, '_'); }
function shortId(id: string) { return id.split('-')[0]; }
async function appendPackageToArchive(pkgId: string, archive: archiver.Archiver) {
  const pkg = await prisma.permitPackage.findUnique({
    where: { id: pkgId },
    include: { customer: true, property: true, attachments: true, checklist: true, statuses: true },
  });
  if (!pkg) { archive.append(`Missing package ${pkgId}\n`, { name: `MISSING/MISSING_${pkgId}.txt` }); return; }

  const base = `${safeName(pkg.title)}-${shortId(pkg.id)}`;
  const manifest = {
    package: { id: pkg.id, title: pkg.title, jurisdiction: pkg.jurisdiction, status: pkg.status, dueDate: pkg.dueDate, createdAt: pkg.createdAt },
    customer: pkg.customer, property: pkg.property,
    statuses: pkg.statuses, checklist: pkg.checklist,
    attachments: pkg.attachments.map(a => ({ id: a.id, filename: a.filename, checksum: a.checksum }))
  };
  archive.append(Buffer.from(JSON.stringify(manifest, null, 2), 'utf-8'), { name: `${base}/manifest.json` });

  const csvHeader = 'title,status,required,dueDate,assigneeId,notes\n';
  const csvRows = pkg.checklist.map(i =>
    [
      `"${(i.title ?? '').replace(/"/g, '""')}"`,
      i.status, i.required,
      i.dueDate ?? '', i.assigneeId ?? '',
      `"${(i.notes ?? '').replace(/"/g, '""')}"`,
    ].join(',')
  ).join('\n');
  archive.append(Buffer.from(csvHeader + csvRows, 'utf-8'), { name: `${base}/checklist.csv` });

  for (const a of pkg.attachments) {
    try { archive.file(a.filePath, { name: `${base}/documents/${a.filename}` }); }
    catch { archive.append(`Missing file for attachment ${a.id} (${a.filename})\n`, { name: `${base}/MISSING_FILES.txt` }); }
  }
}
// single package bundle
app.get('/packages/:id/bundle.zip', async (req, res) => {
  const id = req.params.id;
  const pkg = await prisma.permitPackage.findUnique({ where: { id }});
  if (!pkg) return res.status(404).json({ error: 'Package not found' });

  const safeTitle = safeName(pkg.title || 'package');
  res.setHeader('Content-Type', 'application/zip');
  res.setHeader('Content-Disposition', `attachment; filename="${safeTitle}-bundle.zip"`);

  const archive = archiver('zip', { zlib: { level: 9 }});
  archive.on('error', err => { console.error(err); try { res.status(500).end(); } catch {} });
  archive.pipe(res);
  await appendPackageToArchive(id, archive);
  archive.finalize();
});
// bulk bundles
app.post('/packages/bulk-bundle.zip', async (req, res) => {
  const ids = (req.body?.ids ?? []) as string[];
  if (!Array.isArray(ids) || ids.length === 0) return res.status(400).json({ error: 'ids array required' });
  if (ids.length > 200) return res.status(400).json({ error: 'Too many ids (max 200)' });

  const stamp = new Date().toISOString().slice(0,10).replace(/-/g,'');
  res.setHeader('Content-Type', 'application/zip');
  res.setHeader('Content-Disposition', `attachment; filename="bulk-${stamp}.zip"`);

  const archive = archiver('zip', { zlib: { level: 9 }});
  archive.on('error', err => { console.error(err); try { res.status(500).end(); } catch {} });
  archive.pipe(res);
  for (const id of ids) await appendPackageToArchive(id, archive);
  archive.finalize();
});

const PORT = 8080;
app.listen(PORT, () => console.log(`API listening on :${PORT}`));
EOF

cat > "${API_DIR}/seed-admin.ts" <<'EOF'
import 'dotenv/config';
import { PrismaClient } from '@prisma/client';
import bcrypt from 'bcrypt';
const prisma = new PrismaClient();
(async()=>{
  const email = 'admin@example.com';
  const existing = await prisma.user.findUnique({ where: { email }});
  if (existing) { console.log('Admin exists'); process.exit(0); }
  const passwordHash = await bcrypt.hash('ChangeMe!23', 10);
  await prisma.user.create({ data: { email, passwordHash, role: 'Admin', name: 'Admin' }});
  console.log('Created admin@example.com / ChangeMe!23');
  process.exit(0);
})();
EOF

# -----------------------------
# WEB
# -----------------------------
cat > "${WEB_DIR}/Dockerfile" <<'EOF'
FROM node:22-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginx:1.27-alpine
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 80
EOF

cat > "${WEB_DIR}/package.json" <<'EOF'
{
  "name": "permit-web",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview --port 4173"
  },
  "dependencies": {
    "axios": "^1.7.7",
    "@tanstack/react-query": "^5.51.21",
    "react": "^19.0.0",
    "react-dom": "^19.0.0",
    "react-router-dom": "^7.0.0"
  },
  "devDependencies": {
    "@types/react": "^18.3.5",
    "@types/react-dom": "^18.3.0",
    "typescript": "^5.5.4",
    "vite": "^5.4.3",
    "@vitejs/plugin-react": "^4.3.1"
  }
}
EOF

mkdir -p "${WEB_DIR}/src"
cat > "${WEB_DIR}/index.html" <<'EOF'
<!doctype html>
<html>
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
    <title>Permit Packages</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
EOF

cat > "${WEB_DIR}/tsconfig.json" <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "jsx": "react-jsx",
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "esModuleInterop": true,
    "strict": true,
    "skipLibCheck": true
  }
}
EOF

cat > "${WEB_DIR}/vite.config.ts" <<'EOF'
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
export default defineConfig({ plugins: [react()] });
EOF

cat > "${WEB_DIR}/src/lib.ts" <<'EOF'
import axios from 'axios';
export const API_URL = (import.meta.env.VITE_API_URL ?? 'http://localhost:8080') as string;
export const api = axios.create({ baseURL: API_URL });
EOF

mkdir -p "${WEB_DIR}/src/pages"
cat > "${WEB_DIR}/src/main.tsx" <<'EOF'
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { createBrowserRouter, RouterProvider } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import App from './pages/App';
import PackagesList from './pages/PackagesList';
import PackageDetail from './pages/PackageDetail';

const qc = new QueryClient();
const router = createBrowserRouter([
  { path: "/", element: <App />, children: [
    { index: true, element: <PackagesList /> },
    { path: "packages/:id", element: <PackageDetail /> }
  ]}
]);

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={qc}>
      <RouterProvider router={router} />
    </QueryClientProvider>
  </StrictMode>
);
EOF

cat > "${WEB_DIR}/src/pages/App.tsx" <<'EOF'
import { Outlet } from 'react-router-dom';
export default function App(){
  return (
    <div style={{maxWidth: 1100, margin:'20px auto', fontFamily:'system-ui, sans-serif'}}>
      <h1>Permit Package Manager</h1>
      <Outlet />
    </div>
  );
}
EOF

cat > "${WEB_DIR}/src/pages/PackagesList.tsx" <<'EOF'
import { useQuery } from '@tanstack/react-query';
import { api } from '../lib';
import { useMemo, useState } from 'react';

export default function PackagesList(){
  const [q,setQ]=useState('');
  const [status,setStatus]=useState('');
  const [selected, setSelected] = useState<Record<string, boolean>>({});

  const { data, isLoading, refetch } = useQuery({
    queryKey:['packages', q, status],
    queryFn: async ()=>{
      const res = await api.get('/packages', { params:{ q, status, page:1, limit:50 }});
      return res.data as { items:any[]; total:number };
    }
  });

  const items = data?.items ?? [];
  const ids = useMemo(()=> Object.keys(selected).filter(id => selected[id]), [selected]);
  const allChecked = items.length>0 && items.every(p => selected[p.id]);

  async function downloadBulk() {
    if (ids.length === 0) return;
    const res = await api.post('/packages/bulk-bundle.zip', { ids }, { responseType: 'blob' });
    const blob = new Blob([res.data], { type: 'application/zip' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url; a.download = `bulk-${new Date().toISOString().slice(0,10)}.zip`;
    document.body.appendChild(a); a.click(); a.remove();
    URL.revokeObjectURL(url);
  }

  function toggleAll() {
    if (!items.length) return;
    const next: Record<string, boolean> = {};
    const newVal = !allChecked;
    items.forEach(p => { next[p.id] = newVal; });
    setSelected(next);
  }

  function toggleOne(id: string, val: boolean) {
    setSelected(prev => ({ ...prev, [id]: val }));
  }

  return (
    <div>
      <div style={{display:'flex', gap:8, alignItems:'center'}}>
        <input placeholder="Search" value={q} onChange={e=>setQ(e.target.value)} />
        <select value={status} onChange={e=>setStatus(e.target.value)}>
          <option value="">All</option>
          {['Draft','DataCollected','FormsFilled','ReadyToSubmit','Submitted','Approved','Rejected'].map(s=><option key={s} value={s}>{s}</option>)}
        </select>
        <button onClick={()=>refetch()}>Filter</button>
        <div style={{marginLeft:'auto', display:'flex', gap:8}}>
          <button disabled={ids.length===0} onClick={downloadBulk}>Download Selected (.zip)</button>
        </div>
      </div>

      {isLoading ? <p>Loading…</p> : (
        <table width="100%" cellPadding="6">
          <thead>
            <tr>
              <th><input type="checkbox" checked={allChecked} onChange={toggleAll}/></th>
              <th>Title</th><th>Customer</th><th>Jurisdiction</th><th>Status</th>
            </tr>
          </thead>
          <tbody>
            {items.map(p=>(
              <tr key={p.id}>
                <td><input type="checkbox" checked={!!selected[p.id]} onChange={e=>toggleOne(p.id, e.target.checked)}/></td>
                <td style={{cursor:'pointer', textDecoration:'underline'}} onClick={()=>location.href=`/packages/${p.id}`}>{p.title}</td>
                <td>{p.customer?.name ?? '—'}</td>
                <td>{p.jurisdiction}</td>
                <td>{p.status}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}
EOF

cat > "${WEB_DIR}/src/pages/PackageDetail.tsx" <<'EOF'
import { useParams } from 'react-router-dom';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { api, API_URL } from '../lib';

function Checklist({ pkgId }:{pkgId:string}){
  const qc = useQueryClient();
  const { data, isLoading } = useQuery({ queryKey:['checklist', pkgId], queryFn: async()=> (await api.get(`/packages/${pkgId}/checklist`)).data as any[] });
  const create = useMutation({ mutationFn: () => api.post(`/packages/${pkgId}/checklist`, { title:'New Item', required:true }), onSuccess: ()=> qc.invalidateQueries({queryKey:['checklist', pkgId]}) });
  const update = useMutation({ mutationFn: (payload:any)=> api.put(`/packages/${pkgId}/checklist/${payload.id}`, payload), onSuccess: ()=> qc.invalidateQueries({queryKey:['checklist', pkgId]}) });
  const remove = useMutation({ mutationFn: (id:string)=> api.delete(`/packages/${pkgId}/checklist/${id}`), onSuccess: ()=> qc.invalidateQueries({queryKey:['checklist', pkgId]}) });

  if (isLoading) return <p>Loading checklist…</p>;
  const items = data ?? [];
  const req = items.filter((x:any)=>x.required);
  const done = req.filter((x:any)=>x.status==='Done').length;
  const pct = req.length ? Math.round((done/req.length)*100) : 0;

  return (
    <section>
      <h3>Checklist ({pct}% required complete)</h3>
      <progress max={100} value={pct} style={{width:'100%'}}/>
      <table width="100%" cellPadding="6">
        <thead><tr><th>Title</th><th>Status</th><th>Req</th><th>Due</th><th></th></tr></thead>
        <tbody>
        {items.map((i:any)=>(
          <tr key={i.id}>
            <td><input defaultValue={i.title} onBlur={e=> update.mutate({ id:i.id, title:e.target.value })}/></td>
            <td>
              <select value={i.status} onChange={e=> update.mutate({ id:i.id, status:e.target.value })}>
                {['Pending','InProgress','Blocked','Done'].map(s=> <option key={s}>{s}</option>)}
              </select>
            </td>
            <td><input type="checkbox" checked={i.required} onChange={e=> update.mutate({ id:i.id, required:e.target.checked })}/></td>
            <td><input type="date" defaultValue={i.dueDate?.slice(0,10)} onBlur={e=> update.mutate({ id:i.id, dueDate:e.target.value })}/></td>
            <td><button onClick={()=> remove.mutate(i.id)}>Delete</button></td>
          </tr>
        ))}
        <tr><td colSpan={5}><button onClick={()=> create.mutate()}>+ Add Item</button></td></tr>
        </tbody>
      </table>
    </section>
  );
}

function Documents({ pkgId }:{pkgId:string}){
  const qc = useQueryClient();
  const { data, isLoading } = useQuery({ queryKey:['package', pkgId], queryFn: async()=> (await api.get(`/packages/${pkgId}`)).data });
  if (isLoading) return <p>Loading…</p>;
  const files = data.attachments as any[];

  return (
    <section>
      <h3>Documents</h3>
      <input type="file" onChange={async e=>{
        const f = e.target.files?.[0]; if(!f) return;
        const fd = new FormData(); fd.append('file', f);
        await api.post(`/packages/${pkgId}/attachments`, fd);
        await qc.invalidateQueries({ queryKey:['package', pkgId]});
      }}/>
      <ul>
        {files.map((f:any)=> <li key={f.id}><a href={`${API_URL}/files/${f.id}`} target="_blank">{f.filename}</a></li>)}
      </ul>
    </section>
  );
}

export default function PackageDetail(){
  const { id = '' } = useParams();
  const qc = useQueryClient();
  const pkg = useQuery({ queryKey:['package', id], queryFn: async()=> (await api.get(`/packages/${id}`)).data });
  const setStatus = useMutation({
    mutationFn: async (status:string)=> (await api.post(`/packages/${id}/status`, { status })).data,
    onSuccess: ()=> qc.invalidateQueries({ queryKey:['package', id] })
  });

  if (pkg.isLoading) return <p>Loading…</p>;
  const p = pkg.data;

  return (
    <div>
      <h2>{p.title}</h2>

      {/* Bundle export */}
      <section style={{ margin: '12px 0' }}>
        <a href={`${API_URL}/packages/${id}/bundle.zip`} target="_blank" rel="noopener">
          <button>Download Bundle (.zip)</button>
        </a>
      </section>

      <p><b>Customer:</b> {p.customer?.name ?? '—'} | <b>Property:</b> {p.property?.address?.line1 ?? '—'}</p>
      <label>Status:{" "}
        <select value={p.status} onChange={e=> setStatus.mutate(e.target.value)}>
          {['Draft','DataCollected','FormsFilled','ReadyToSubmit','Submitted','Approved','Rejected'].map(s=> <option key={s}>{s}</option>)}
        </select>
      </label>
      <Checklist pkgId={id} />
      <Documents pkgId={id} />
    </div>
  );
}
EOF

# -----------------------------
# README
# -----------------------------
cat > "${APP_DIR}/README.md" <<'EOF'
# Permit Package Manager (MVP v2)

- Self-hosted on Ubuntu via Docker Compose
- PostgreSQL + Node/Express API + React Web
- Features: Packages, Attachments, Checklist (gated), ZIP export (single + bulk)

## Start
```bash
docker compose build
docker compose up -d
docker compose exec api npx prisma generate
docker compose exec api bash -lc 'export DATABASE_URL="postgresql://${POSTGRES_USER}:${POSTGRES_PASSWORD}@db:5432/${POSTGRES_DB}?schema=public"; npx prisma migrate deploy'
docker compose exec api npm run build
docker compose exec api node dist/seed-admin.js


Web: http://localhost:5173
API: http://localhost:8080/health
Admin: admin@example.com / ChangeMe!23
EOF
