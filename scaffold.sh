#!/usr/bin/env bash
set -euo pipefail
set -x

# Scaffold: Permit Package Manager (Next.js API + Admin UI, React SPA, Flutter client)
# Requirements: git, node>=20, npm, docker (optional), flutter SDK (optional)

ROOT="permit-manager"

say() { printf "\n[scaffold] %s\n" "$*"; }

mkdir -p "$ROOT"
cd "$ROOT"

echo "# Permit Package Manager" > README.md

############################################
# server-next: Next.js 14 API + Admin UI
############################################

say "Creating Next.js server API"
mkdir -p server-next/{app/api,app/(auth)/login,app/packages,app/packages/[id],prisma,src/lib,uploads,public}

cat > server-next/package.json <<'EOF'
{
  "name": "permit-server",
  "private": true,
  "scripts": {
    "dev": "next dev",
    "build": "next build",
    "start": "HOST=0.0.0.0 next start",
    "prisma:gen": "prisma generate",
    "prisma:migrate": "prisma migrate dev",
    "seed": "tsx prisma/seed.ts"
  },
  "dependencies": {
    "@auth/prisma-adapter": "^2.7.3",
    "@prisma/client": "^5.16.1",
    "bcryptjs": "^2.4.3",
    "next": "14.2.5",
    "next-auth": "^5.0.0-beta.22",
    "pdf-lib": "^1.17.1",
    "react": "18.2.0",
    "react-dom": "18.2.0"
  },
  "devDependencies": {
    "tsx": "^4.19.0",
    "@types/bcryptjs": "^2.4.2",
    "@types/node": "^20.12.12",
    "@types/react": "^18.2.46",
    "prisma": "^5.16.1",
    "ts-node": "^10.9.2",
    "typescript": "^5.4.5"
  }
}
EOF

cat > server-next/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "ES2020",
    "lib": ["dom", "dom.iterable", "es2020"],
    "allowJs": false,
    "skipLibCheck": true,
    "strict": true,
    "forceConsistentCasingInFileNames": true,
    "noEmit": true,
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "resolveJsonModule": true,
    "isolatedModules": true,
    "jsx": "preserve",
    "baseUrl": ".",
    "paths": { "@/*": ["./*"] }
  },
  "include": ["next-env.d.ts", "**/*.ts", "**/*.tsx"],
  "exclude": ["node_modules"]
}
EOF

cat > server-next/next.config.js <<'EOF'
/** @type {import('next').NextConfig} */
const nextConfig = {};
module.exports = nextConfig;
EOF

cat > server-next/.env.example <<'EOF'
DB_PROVIDER=sqlite
DATABASE_URL="file:./dev.db"
NEXTAUTH_URL=http://localhost:3000
NEXTAUTH_SECRET=changeme
UPLOAD_DIR=./uploads
EOF

cat > server-next/prisma/schema.prisma <<'EOF'
generator client {
  provider = "prisma-client-js"
}

datasource db {
  provider = env("DB_PROVIDER")
  url      = env("DATABASE_URL")
}

enum Role { ADMIN USER }
enum Status { NEW IN_REVIEW SUBMITTED APPROVED REJECTED }

model User {
  id           String   @id @default(cuid())
  email        String   @unique
  name         String?
  role         Role     @default(USER)
  passwordHash String
  createdAt    DateTime @default(now())
  updatedAt    DateTime @updatedAt
  accounts     Account[]
  sessions     Session[]
}

model Customer {
  id        String  @id @default(cuid())
  name      String
  email     String?
  phone     String?
  address   String?
  createdAt DateTime @default(now())
  packages  PermitPackage[]
  @@index([name])
}

model Contractor {
  id        String  @id @default(cuid())
  name      String
  license   String?
  email     String?
  phone     String?
  createdAt DateTime @default(now())
  packages  PermitPackage[]
  @@index([name])
}

model County {
  id         String  @id @default(cuid())
  name       String  @unique
  checklists ChecklistItemTemplate[]
  templates  DocumentTemplate[]
}

model ChecklistItemTemplate {
  id       String  @id @default(cuid())
  county   County  @relation(fields: [countyId], references: [id])
  countyId String
  title    String
  required Boolean @default(true)
  order    Int     @default(0)
  @@unique([countyId, title], name: "countyId_title")
}

model PermitPackage {
  id           String   @id @default(cuid())
  title        String
  status       Status   @default(NEW)
  customer     Customer @relation(fields: [customerId], references: [id])
  customerId   String
  contractor   Contractor? @relation(fields: [contractorId], references: [id])
  contractorId String?
  county       County   @relation(fields: [countyId], references: [id])
  countyId     String
  dueDate      DateTime?
  createdAt    DateTime @default(now())
  updatedAt    DateTime @updatedAt
  checklist    PackageChecklistItem[]
  documents    PackageDocument[]
  attachments  Attachment[]
  logs         ActivityLog[]
  @@index([status, countyId])
  @@index([createdAt])
}

model PackageChecklistItem {
  id          String        @id @default(cuid())
  pkg         PermitPackage @relation(fields: [packageId], references: [id])
  packageId   String
  title       String
  required    Boolean @default(true)
  completed   Boolean @default(false)
  completedAt DateTime?
}

model DocumentTemplate {
  id       String  @id @default(cuid())
  county   County  @relation(fields: [countyId], references: [id])
  countyId String
  title    String
  pdfPath  String
  fields   Json
}

model PackageDocument {
  id         String        @id @default(cuid())
  pkg        PermitPackage @relation(fields: [packageId], references: [id])
  packageId  String
  template   DocumentTemplate? @relation(fields: [templateId], references: [id])
  templateId String?
  pdfPath    String
  data       Json
  createdAt  DateTime @default(now())
}

model Attachment {
  id         String        @id @default(cuid())
  pkg        PermitPackage @relation(fields: [packageId], references: [id])
  packageId  String
  path       String
  type       String
  uploadedBy String?
  createdAt  DateTime @default(now())
}

model ActivityLog {
  id        String        @id @default(cuid())
  pkg       PermitPackage @relation(fields: [packageId], references: [id])
  packageId String
  action    String
  actor     User? @relation(fields: [actorId], references: [id])
  actorId   String?
  at        DateTime @default(now())
}

model Account {
  id                String  @id @default(cuid())
  userId            String
  type              String
  provider          String
  providerAccountId String
  refresh_token     String? @db.Text
  access_token      String? @db.Text
  expires_at        Int?
  token_type        String?
  scope             String?
  id_token          String? @db.Text
  session_state     String?
  user              User    @relation(fields: [userId], references: [id], onDelete: Cascade)
  @@unique([provider, providerAccountId])
}

model Session {
  id           String   @id @default(cuid())
  sessionToken String   @unique
  userId       String
  expires      DateTime
  user         User     @relation(fields: [userId], references: [id], onDelete: Cascade)
}

model VerificationToken {
  identifier String
  token      String   @unique
  expires    DateTime
  @@unique([identifier, token])
}
EOF

cat > server-next/prisma/seed.ts <<'EOF'
import { PrismaClient, Role } from "@prisma/client";
import bcrypt from "bcryptjs";
const prisma = new PrismaClient();

const counties = [
  "Alachua","Baker","Bay","Bradford","Brevard","Broward","Calhoun","Charlotte","Citrus","Clay","Collier","Columbia","DeSoto","Dixie","Duval","Escambia","Flagler","Franklin","Gadsden","Gilchrist","Glades","Gulf","Hamilton","Hardee","Hendry","Hernando","Highlands","Hillsborough","Holmes","Indian River","Jackson","Jefferson","Lafayette","Lake","Lee","Leon","Levy","Liberty","Madison","Manatee","Marion","Martin","Miami-Dade","Monroe","Nassau","Okaloosa","Okeechobee","Orange","Osceola","Palm Beach","Pasco","Pinellas","Polk","Putnam","Santa Rosa","Sarasota","Seminole","St. Johns","St. Lucie","Sumter","Suwannee","Taylor","Union","Volusia","Wakulla","Walton","Washington"
];

async function main() {
  const passwordHash = await bcrypt.hash("admin123", 10);
  await prisma.user.upsert({ where: { email: "admin@example.com" }, update: {}, create: { email: "admin@example.com", name: "Admin", role: Role.ADMIN, passwordHash } });

  for (const name of counties) {
    const c = await prisma.county.upsert({ where: { name }, update: {}, create: { name } });
    const defaults = ["Application Form", "Site Plan", "Contractor License Copy", "Owner Authorization", "Notice of Commencement"];
    for (let i = 0; i < defaults.length; i++) {
      await prisma.checklistItemTemplate.upsert({
        where: { countyId_title: { countyId: c.id, title: defaults[i] } },
        update: {},
        create: { countyId: c.id, title: defaults[i], order: i, required: true }
      } as any);
    }
  }
}

main().finally(() => prisma.$disconnect());
EOF

cat > server-next/src/auth.ts <<'EOF'
import NextAuth from "next-auth";
import Credentials from "next-auth/providers/credentials";
import { PrismaClient } from "@prisma/client";
import { PrismaAdapter } from "@auth/prisma-adapter";
import bcrypt from "bcryptjs";

const prisma = new PrismaClient();

export const { auth, handlers, signIn, signOut } = NextAuth({
  adapter: PrismaAdapter(prisma),
  session: { strategy: "database" },
  providers: [
    Credentials({
      name: "Credentials",
      credentials: { email: {}, password: {} },
      async authorize(creds) {
        if (!creds?.email || !creds?.password) return null;
        const user = await prisma.user.findUnique({ where: { email: creds.email } });
        if (!user) return null;
        const ok = await bcrypt.compare(creds.password, user.passwordHash);
        if (!ok) return null;
        return { id: user.id, email: user.email, name: user.name, role: user.role } as any;
      },
    }),
  ],
  callbacks: {
    async session({ session, user }) {
      if (user) (session as any).role = (user as any).role;
      return session;
    },
  },
  pages: { signIn: "/login" },
  secret: process.env.NEXTAUTH_SECRET,
});
EOF

mkdir -p server-next/app/api/auth/[...nextauth]
cat > server-next/app/api/auth/[...nextauth]/route.ts <<'EOF'
import { handlers } from "@/src/auth";
export const { GET, POST } = handlers;
EOF

cat > server-next/src/lib/fs.ts <<'EOF'
import { mkdir, writeFile } from "fs/promises";
import { existsSync } from "fs";
import path from "path";

export const uploadDir = process.env.UPLOAD_DIR || "./uploads";
export async function ensureDir(sub: string = "") {
  const p = path.join(uploadDir, sub);
  if (!existsSync(p)) await mkdir(p, { recursive: true });
  return p;
}
export async function saveBlob(file: File, subdir: string) {
  const dir = await ensureDir(subdir);
  const ab = await file.arrayBuffer();
  const buf = Buffer.from(ab);
  const filename = `${Date.now()}-${file.name.replace(/\s+/g, "_")}`;
  const full = path.join(dir, filename);
  await writeFile(full, buf);
  return full;
}
EOF

cat > server-next/src/lib/pdf.ts <<'EOF'
import { PDFDocument } from "pdf-lib";
import { readFile, writeFile } from "fs/promises";

export async function inspectFields(pdfPath: string) {
  const bytes = await readFile(pdfPath);
  const pdfDoc = await PDFDocument.load(bytes);
  const form = pdfDoc.getForm();
  const fields = form.getFields().map((f) => ({ name: f.getName() }));
  return fields;
}

export async function fillPdf(pdfPath: string, data: Record<string, any>, outPath: string) {
  const bytes = await readFile(pdfPath);
  const pdfDoc = await PDFDocument.load(bytes);
  const form = pdfDoc.getForm();
  const all = new Map(form.getFields().map((f) => [f.getName(), f]));
  for (const [k, v] of Object.entries(data)) {
    const f = all.get(k);
    if (!f) continue;
    try {
      // try text/select
      // @ts-ignore
      if (typeof v === 'string' || typeof v === 'number') {
        // @ts-ignore
        f.setText?.(String(v));
        // @ts-ignore
        f.select?.(String(v));
      }
      // checkboxes
      // @ts-ignore
      if (typeof v === 'boolean') v ? f.check?.() : f.uncheck?.();
    } catch {}
  }
  form.updateFieldAppearances();
  const filled = await pdfDoc.save();
  await writeFile(outPath, filled);
  return outPath;
}
EOF

# API routes
mkdir -p server-next/app/api/{counties,templates,packages}/
mkdir -p server-next/app/api/templates/[id]/
mkdir -p server-next/app/api/packages/[id]/attachments

cat > server-next/app/api/counties/route.ts <<'EOF'
import { NextResponse } from "next/server";
import { PrismaClient } from "@prisma/client";
const prisma = new PrismaClient();

export async function GET() {
  const items = await prisma.county.findMany({ orderBy: { name: 'asc' } });
  return NextResponse.json(items);
}
EOF

cat > server-next/app/api/templates/route.ts <<'EOF'
import { NextResponse } from "next/server";
import { PrismaClient } from "@prisma/client";
import { saveBlob } from "@/src/lib/fs";
import { inspectFields } from "@/src/lib/pdf";

const prisma = new PrismaClient();

export async function POST(req: Request) {
  const form = await req.formData();
  const countyId = String(form.get("countyId"));
  const title = String(form.get("title"));
  const file = form.get("file");
  if (!(file instanceof File)) return NextResponse.json({ error: "file required" }, { status: 400 });
  const path = await saveBlob(file, "templates");
  const fields = await inspectFields(path);
  const rec = await prisma.documentTemplate.create({ data: { countyId, title, pdfPath: path, fields } });
  return NextResponse.json(rec);
}
EOF

cat > server-next/app/api/templates/[id]/fill/route.ts <<'EOF'
import { NextResponse } from "next/server";
import { PrismaClient } from "@prisma/client";
import { fillPdf } from "@/src/lib/pdf";
import path from "path";

const prisma = new PrismaClient();

export async function POST(req: Request, { params }: { params: { id: string } }) {
  const { packageId, data } = await req.json();
  const t = await prisma.documentTemplate.findUnique({ where: { id: params.id } });
  if (!t) return NextResponse.json({ error: "not found" }, { status: 404 });
  const out = path.join(process.env.UPLOAD_DIR || "./uploads", "filled", `${params.id}-${Date.now()}.pdf`);
  const pdfPath = await fillPdf(t.pdfPath, data, out);
  const doc = await prisma.packageDocument.create({ data: { packageId, templateId: t.id, pdfPath, data } });
  return NextResponse.json(doc);
}
EOF

cat > server-next/app/api/packages/route.ts <<'EOF'
import { NextResponse } from "next/server";
import { PrismaClient, Status } from "@prisma/client";
const prisma = new PrismaClient();

export async function GET(req: Request) {
  const { searchParams } = new URL(req.url);
  const q = searchParams.get('q') || undefined;
  const status = searchParams.get('status') as Status | null;
  const countyId = searchParams.get('countyId') || undefined;
  const where: any = {};
  if (q) where.OR = [
    { title: { contains: q, mode: 'insensitive' } },
    { customer: { name: { contains: q, mode: 'insensitive' } } },
    { contractor: { name: { contains: q, mode: 'insensitive' } } },
  ];
  if (status) where.status = status;
  if (countyId) where.countyId = countyId;
  const items = await prisma.permitPackage.findMany({ where, include: { customer: true, county: true }, orderBy: { updatedAt: 'desc' } });
  return NextResponse.json(items);
}

export async function POST(req: Request) {
  const body = await req.json();
  const pkg = await prisma.permitPackage.create({ data: body });
  const templates = await prisma.checklistItemTemplate.findMany({ where: { countyId: pkg.countyId }, orderBy: { order: 'asc' } });
  await prisma.$transaction(templates.map((t) => prisma.packageChecklistItem.create({ data: { packageId: pkg.id, title: t.title, required: t.required } })));
  return NextResponse.json(pkg, { status: 201 });
}
EOF

cat > server-next/app/api/packages/[id]/attachments/route.ts <<'EOF'
import { NextResponse } from "next/server";
import { PrismaClient } from "@prisma/client";
import { saveBlob } from "@/src/lib/fs";

const prisma = new PrismaClient();

export async function POST(req: Request, { params }: { params: { id: string } }) {
  const form = await req.formData();
  const file = form.get("file");
  if (!(file instanceof File)) return NextResponse.json({ error: "file required" }, { status: 400 });
  const p = await saveBlob(file, `packages/${params.id}/attachments`);
  const rec = await prisma.attachment.create({ data: { packageId: params.id, path: p, type: (file as File).type.startsWith('image/') ? 'photo' : 'doc' } });
  return NextResponse.json(rec);
}
EOF

cat > server-next/app/api/packages/[id]/route.ts <<'EOF'
import { NextResponse } from "next/server";
import { PrismaClient } from "@prisma/client";
const prisma = new PrismaClient();

export async function GET(_req: Request, { params }: { params: { id: string } }) {
  const pkg = await prisma.permitPackage.findUnique({ where: { id: params.id }, include: { checklist: true, attachments: true, customer: true, county: true } });
  if (!pkg) return NextResponse.json({ error: 'not found' }, { status: 404 });
  return NextResponse.json(pkg);
}
EOF

# Minimal Admin UI
cat > server-next/app/(auth)/login/page.tsx <<'EOF'
'use client';
import { useState } from 'react';

export default function LoginPage() {
  const [email, setEmail] = useState('admin@example.com');
  const [password, setPassword] = useState('admin123');
  async function submit(e: any) {
    e.preventDefault();
    await fetch('/api/auth/callback/credentials', { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ email, password, json: 'true' }) });
    location.href = '/packages';
  }
  return (
    <form onSubmit={submit} className="max-w-sm mx-auto p-6">
      <h1 className="text-xl mb-4">Sign in</h1>
      <input className="border p-2 w-full mb-2" value={email} onChange={e=>setEmail(e.target.value)} placeholder="email" />
      <input className="border p-2 w-full mb-4" type="password" value={password} onChange={e=>setPassword(e.target.value)} placeholder="password" />
      <button className="border px-4 py-2">Login</button>
    </form>
  );
}
EOF

cat > server-next/app/packages/page.tsx <<'EOF'
'use client';
import { useEffect, useState } from 'react';

export default function PackagesPage() {
  const [items, setItems] = useState<any[]>([]);
  const [q, setQ] = useState('');
  useEffect(() => { fetch('/api/packages').then(r=>r.json()).then(setItems); }, []);
  async function search() { const r = await fetch(`/api/packages?q=${encodeURIComponent(q)}`); setItems(await r.json()); }
  return (
    <div className="p-6">
      <div className="flex gap-2 mb-4">
        <input className="border p-2" value={q} onChange={e=>setQ(e.target.value)} placeholder="search" />
        <button className="border px-3" onClick={search}>Search</button>
      </div>
      <ul className="space-y-2">
        {items.map(p => (
          <li key={p.id} className="border p-3">
            <a href={`/packages/${p.id}`} className="font-semibold">{p.title}</a>
            <div className="text-sm">{p.customer?.name} • {p.county?.name} • {p.status}</div>
          </li>
        ))}
      </ul>
    </div>
  );
}
EOF

cat > server-next/app/packages/[id]/page.tsx <<'EOF'
'use client';
import { useEffect, useState, useRef } from 'react';

export default function PackageDetail({ params }: any) {
  const { id } = params;
  const [pkg, setPkg] = useState<any>();
  const fileRef = useRef<HTMLInputElement>(null);
  useEffect(() => { fetch(`/api/packages/${id}`).then(r=>r.json()).then(setPkg); }, [id]);
  async function upload() {
    const f = fileRef.current?.files?.[0];
    if (!f) return;
    const fd = new FormData(); fd.append('file', f);
    await fetch(`/api/packages/${id}/attachments`, { method: 'POST', body: fd });
    location.reload();
  }
  if (!pkg) return null;
  return (
    <div className="p-6 space-y-4">
      <h1 className="text-xl">{pkg.title}</h1>
      <div>Status: {pkg.status}</div>
      <div>
        <input type="file" ref={fileRef} />
        <button className="border px-3" onClick={upload}>Upload Attachment</button>
      </div>
      <h2 className="font-semibold">Checklist</h2>
      <ul>
        {pkg.checklist?.map((c: any) => <li key={c.id}>[{c.completed? 'x':' '}] {c.title}</li>)}
      </ul>
    </div>
  );
}
EOF

# Docker
cat > server-next/docker-compose.yml <<'EOF'
version: '3.8'
services:
  db:
    image: postgres:15
    environment:
      POSTGRES_PASSWORD: postgres
      POSTGRES_USER: postgres
      POSTGRES_DB: permits
    volumes:
      - db:/var/lib/postgresql/data
    ports: ["5432:5432"]
  app:
    build: .
    environment:
      DB_PROVIDER: postgresql
      DATABASE_URL: postgresql://postgres:postgres@db:5432/permits
      NEXTAUTH_URL: http://localhost:3000
      NEXTAUTH_SECRET: changeme
      UPLOAD_DIR: /app/uploads
    volumes:
      - ./uploads:/app/uploads
    ports:
      - "3000:3000"
    depends_on: [db]
volumes:
  db:
EOF

cat > server-next/Dockerfile <<'EOF'
FROM node:20-alpine
WORKDIR /app
COPY package*.json ./
RUN npm install
COPY . .
RUN npx prisma generate && npm run build
EXPOSE 3000
CMD ["npm","start"]
EOF

############################################
# react-client (optional)
############################################

say "Creating React SPA"
mkdir -p react-client/src

cat > react-client/package.json <<'EOF'
{
  "name": "permit-react-client",
  "private": true,
  "version": "0.1.0",
  "scripts": { "dev": "vite" },
  "dependencies": { "react": "18.2.0", "react-dom": "18.2.0" },
  "devDependencies": { "vite": "^5.2.0", "@types/react": "^18.2.46", "@types/react-dom": "^18.2.18", "typescript": "^5.4.5" }
}
EOF

cat > react-client/vite.config.ts <<'EOF'
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
export default defineConfig({ plugins: [react()] });
EOF

cat > react-client/index.html <<'EOF'
<!doctype html>
<html>
  <head><meta charset="utf-8"/><meta name="viewport" content="width=device-width, initial-scale=1"/><title>Permit React</title></head>
  <body><div id="root"></div><script type="module" src="/src/main.tsx"></script></body>
</html>
EOF

cat > react-client/src/main.tsx <<'EOF'
import React from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
createRoot(document.getElementById('root')!).render(<App/>);
EOF

cat > react-client/src/api.ts <<'EOF'
export const API = (import.meta as any).env?.VITE_API_URL || 'http://localhost:3000';
export async function listPackages(q?: string) {
  const url = new URL('/api/packages', API);
  if (q) url.searchParams.set('q', q);
  const r = await fetch(url.toString(), { credentials: 'include' });
  return r.json();
}
EOF

cat > react-client/src/App.tsx <<'EOF'
import { useEffect, useState } from 'react';
import { listPackages } from './api';
export default function App(){
  const [items, setItems] = useState<any[]>([]);
  const [q, setQ] = useState('');
  useEffect(()=>{ listPackages().then(setItems); },[]);
  return (<div style={{padding:16}}>
    <h1>Permit Packages</h1>
    <input value={q} onChange={e=>setQ(e.target.value)} placeholder="search"/>
    <button onClick={async ()=>setItems(await listPackages(q))}>Search</button>
    <ul>{items.map(p=> <li key={p.id}>{p.title}</li>)}</ul>
  </div>);
}
EOF

############################################
# flutter_client (optional)
############################################

say "Creating Flutter client skeleton"
mkdir -p flutter_client/lib/services

cat > flutter_client/pubspec.yaml <<'EOF'
name: flutter_client
description: Flutter client for Permit Manager
publish_to: 'none'
environment:
  sdk: ">=3.3.0 <4.0.0"
dependencies:
  flutter:
    sdk: flutter
  http: ^1.2.2
  provider: ^6.1.2
  image_picker: ^1.1.2
  path_provider: ^2.1.3
flutter:
  uses-material-design: true
EOF

cat > flutter_client/lib/services/api.dart <<'EOF'
import 'dart:convert';
import 'package:http/http.dart' as http;

class Api {
  final String base;
  Api(this.base);
  Future<List<dynamic>> listPackages({String? q}) async {
    final uri = Uri.parse('$base/api/packages${q!=null?"?q=$q":""}');
    final r = await http.get(uri);
    if (r.statusCode!=200) { throw Exception('HTTP ${r.statusCode}'); }
    return jsonDecode(r.body) as List<dynamic>;
  }
}
EOF

cat > flutter_client/lib/main.dart <<'EOF'
import 'package:flutter/material.dart';
import 'services/api.dart';

void main() { runApp(const MyApp()); }

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(title: 'Permits', home: PackagesScreen(api: Api('http://10.0.2.2:3000')));
  }
}

class PackagesScreen extends StatefulWidget {
  final Api api;
  const PackagesScreen({super.key, required this.api});
  @override State<PackagesScreen> createState() => _PackagesScreenState();
}

class _PackagesScreenState extends State<PackagesScreen> {
  List items = [];
  @override void initState(){ super.initState(); _load(); }
  Future<void> _load() async { final data = await widget.api.listPackages(); setState(()=>items=data); }
  @override
  Widget build(BuildContext ctx){
    return Scaffold(appBar: AppBar(title: const Text('Packages')), body: ListView.builder(
      itemCount: items.length,
      itemBuilder: (_, i){ final p = items[i] as Map<String, dynamic>; return ListTile(title: Text(p['title']), subtitle: Text(p['status'])); }
    ));
  }
}
EOF

############################################
# Docs
############################################

say "Writing docs"
cat > README.md <<'EOF'
# Permit Package Manager

Next.js 14 API + Admin UI with Prisma and pdf-lib. Optional React SPA and Flutter client.

## Quick start

```bash
cd server-next
cp .env.example .env
npm install
npx prisma generate
npx prisma migrate dev --name init
npm run seed
npm run dev
```
Open http://localhost:3000 and sign in with `admin@example.com` / `admin123`.

## Docker

```bash
cd server-next
docker compose up --build
```

## API highlights
- `POST /api/templates` upload PDF template; extracts fields
- `POST /api/templates/:id/fill` fill a PDF with JSON `{ packageId, data }`
- `GET /api/packages?q=...&status=...&countyId=...` search and filter
- `POST /api/packages/:id/attachments` upload attachments
EOF

cat > SPEC-1-Permit-Package-Manager.md <<'EOF'
# SPEC-1-Permit Package Manager

## Background
Contractors in Florida need LAN-first permit package tooling with PDF autofill.

## Requirements (MoSCoW)
- Must: packages CRUD, customer/contractor, PDF templates + autofill, multi-package per customer, attachments, search/filter, roles, 67 counties with editable checklists, download/print.
- Should: activity log, REST for clients.
- Could: email bundles.
- Won't: portal auto submission (MVP).

## Method
- Next.js API + NextAuth + Prisma (SQLite/Postgres). pdf-lib for PDFs. Local uploads. Seed 67 counties.
- Data model and endpoints as in repository.

## Implementation
- See `server-next/` for API and admin UI.
- See `react-client/` and `flutter_client/` for clients.

## Milestones
1) DB + auth + seed
2) PDF upload + inspect
3) Packages + search
4) Fill + download
5) Attachments
6) Admin checklist editor
7) Docker package

## Gathering Results
- Validate flows and measure PDF generation latency (<500ms typical).
EOF

############################################
# Install and initialize server by default
############################################

say "Installing server dependencies"
(
  cd server-next
  cp -n .env.example .env || true
  npm install
  npx prisma generate
  npx prisma migrate dev --name init
  npm run seed
)

say "Done. Start server: cd server-next && npm run dev"
say "Docs written: README.md and SPEC-1-Permit-Package-Manager.md"
