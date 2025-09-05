#!/usr/bin/env bash
set -euo pipefail

DEST="${1:-permit-manager}"
ROOT="$(realpath "${DEST}")"

echo "Scaffolding Permit Package Manager into: ${ROOT}"
mkdir -p "${ROOT}"
cd "${ROOT}"

# ----------------------------
# Root workspace
# ----------------------------
mkdir -p apps/api apps/web packages/shared infra/caddy infra/scripts infra/systemd

cat > package.json <<'EOF'
{
  "name": "permit-manager",
  "private": true,
  "workspaces": ["apps/*", "packages/*"],
  "scripts": {
    "build": "npm -w apps/api run build && npm -w apps/web run build",
    "dev": "concurrently -c auto -n api,web \"npm -w apps/api run dev\" \"npm -w apps/web run dev\"",
    "lint": "npm -w apps/api run lint && npm -w apps/web run lint",
    "format": "npm -w apps/api run format && npm -w apps/web run format",
    "seed": "npm -w apps/api run seed"
  },
  "devDependencies": {
    "concurrently": "^9.1.0"
  }
}
EOF

cat > .gitignore <<'EOF'
# general
node_modules
dist
.env
.env.*
.DS_Store
# prisma
/apps/api/prisma/*.db
# web
apps/web/.vite
apps/web/coverage
# docker
infra/dbdata
caddydata
caddyconfig
# data
/srv/permit-data
EOF

cat > .dockerignore <<'EOF'
node_modules
npm-debug.log
.git
dist
EOF

cat > .env.example <<'EOF'
# API
PORT=8080
JWT_SECRET=change_me

# DB
DATABASE_URL=postgresql://permit:permit@db:5432/permit?schema=public

# FILES
FILE_ROOT=/srv/permit-data

# SMTP (Gmail App Password recommended)
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
SMTP_USER=your.name@gmail.com
SMTP_PASS=your-16-char-app-password
SMTP_FROM="Permits <your.name@gmail.com>"

# WEB
VITE_API_BASE_URL=/api
EOF

cat > tsconfig.base.json <<'EOF'
{
  "compilerOptions": {
    "target": "ES2022",
    "module": "CommonJS",
    "lib": ["ES2022", "DOM"],
    "declaration": true,
    "sourceMap": true,
    "strict": true,
    "esModuleInterop": true,
    "moduleResolution": "Node",
    "skipLibCheck": true,
    "resolveJsonModule": true
  }
}
EOF

# ----------------------------
# Docker compose + Caddy
# ----------------------------
cat > infra/docker-compose.yml <<'EOF'
version: "3.9"
services:
  db:
    image: postgres:15
    environment:
      POSTGRES_DB: permit
      POSTGRES_USER: permit
      POSTGRES_PASSWORD: permit
    volumes:
      - dbdata:/var/lib/postgresql/data
    networks: [pm]

  api:
    build:
      context: ../apps/api
      dockerfile: Dockerfile
    env_file: ../.env
    depends_on: [db]
    volumes:
      - /srv/permit-data:/data
    networks: [pm]

  web:
    build:
      context: ../apps/web
      dockerfile: Dockerfile
    environment:
      VITE_API_BASE_URL: "/api"
    depends_on: [api]
    networks: [pm]

  caddy:
    image: caddy:2
    volumes:
      - ./caddy/Caddyfile:/etc/caddy/Caddyfile
      - caddydata:/data
      - caddyconfig:/config
      - /srv/permit-data:/data
    ports:
      - "80:80"
      - "443:443"
    depends_on: [web, api]
    networks: [pm]

volumes:
  dbdata:
  caddydata:
  caddyconfig:

networks:
  pm:
EOF

cat > infra/caddy/Caddyfile <<'EOF'
:80 {
  encode gzip
  header {
    Strict-Transport-Security "max-age=31536000; includeSubDomains; preload"
    X-Content-Type-Options "nosniff"
    X-Frame-Options "DENY"
    Referrer-Policy "no-referrer"
    Permissions-Policy "geolocation=(), microphone=()"
  }
  @api path /api* /socket.io*
  reverse_proxy @api api:8080
  reverse_proxy web:5173
}
EOF

# ----------------------------
# Systemd units (bare metal)
# ----------------------------
cat > infra/systemd/permit-api.service <<'EOF'
[Unit]
Description=Permit Manager API
After=network.target postgresql.service

[Service]
WorkingDirectory=/opt/permit-manager/apps/api
Environment=NODE_ENV=production
EnvironmentFile=/opt/permit-manager/.env
ExecStart=/usr/bin/node dist/main.js
Restart=always
User=permit
Group=permit

[Install]
WantedBy=multi-user.target
EOF

cat > infra/systemd/permit-web.service <<'EOF'
[Unit]
Description=Permit Manager Web
After=network.target

[Service]
WorkingDirectory=/opt/permit-manager/apps/web
Environment=VITE_API_BASE_URL=/api
ExecStart=/usr/bin/node node_modules/vite/bin/vite.js preview --host 0.0.0.0 --port 5173
Restart=always
User=permit
Group=permit

[Install]
WantedBy=multi-user.target
EOF

cat > infra/scripts/backup.sh <<'EOF'
#!/usr/bin/env bash
set -e
TS=$(date +%F_%H%M%S)
mkdir -p /backups
pg_dump --dbname="$DATABASE_URL" > "/backups/permit_${TS}.sql"
tar -czf "/backups/data_${TS}.tgz" -C / srv/permit-data
echo "Backup complete in /backups"
EOF
chmod +x infra/scripts/backup.sh

# ----------------------------
# Shared types (optional)
# ----------------------------
mkdir -p packages/shared/src
cat > packages/shared/package.json <<'EOF'
{
  "name": "@permit/shared",
  "version": "1.0.0",
  "type": "module",
  "main": "dist/index.js",
  "types": "dist/index.d.ts",
  "scripts": { "build": "tsc -p tsconfig.json" },
  "devDependencies": { "typescript": "^5.5.4" }
}
EOF
cat > packages/shared/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": {
    "outDir": "dist",
    "rootDir": "src"
  },
  "include": ["src"]
}
EOF
cat > packages/shared/src/index.ts <<'EOF'
// shared DTOs could go here later
export type PackageStatus = 'DRAFT' | 'IN_REVIEW' | 'SUBMITTED' | 'APPROVED' | 'REJECTED' | 'CLOSED';
EOF

# ----------------------------
# API (NestJS-ish without CLI)
# ----------------------------
cat > apps/api/package.json <<'EOF'
{
  "name": "permit-api",
  "version": "1.0.0",
  "private": true,
  "main": "dist/main.js",
  "scripts": {
    "build": "tsc -p tsconfig.build.json",
    "dev": "ts-node-dev --respawn --transpile-only src/main.ts",
    "start": "node dist/main.js",
    "prisma:gen": "prisma generate",
    "migrate": "prisma migrate deploy",
    "seed": "ts-node prisma/seed.ts"
  },
  "dependencies": {
    "@nestjs/common": "^11.1.0",
    "@nestjs/core": "^11.1.0",
    "@nestjs/platform-express": "^11.1.0",
    "@nestjs/websockets": "^11.1.0",
    "cookie-parser": "^1.4.6",
    "express": "^4.19.2",
    "jsonwebtoken": "^9.0.2",
    "bcryptjs": "^2.4.3",
    "class-transformer": "^0.5.1",
    "class-validator": "^0.14.1",
    "multer": "^1.4.5-lts.1",
    "nodemailer": "^6.9.13",
    "pdf-lib": "^1.17.1",
    "reflect-metadata": "^0.2.2",
    "rxjs": "^7.8.1",
    "socket.io": "^4.8.1",
    "@prisma/client": "^6.14.0"
  },
  "devDependencies": {
    "@types/express": "^4.17.21",
    "@types/jsonwebtoken": "^9.0.6",
    "@types/node": "^20.14.9",
    "prisma": "^6.14.0",
    "ts-node": "^10.9.2",
    "ts-node-dev": "^2.0.0",
    "typescript": "^5.5.4"
  }
}
EOF

cat > apps/api/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": { "outDir": "dist", "rootDir": "src", "emitDecoratorMetadata": true, "experimentalDecorators": true },
  "include": ["src/**/*.ts"]
}
EOF

cat > apps/api/tsconfig.build.json <<'EOF'
{
  "extends": "./tsconfig.json",
  "exclude": ["**/*.spec.ts", "test"]
}
EOF

mkdir -p apps/api/prisma
cat > apps/api/prisma/schema.prisma <<'EOF'
generator client { provider = "prisma-client-js" }
datasource db {
  provider = "postgresql"
  url      = env("DATABASE_URL")
}

model User {
  id           String   @id @default(cuid())
  email        String   @unique
  displayName  String
  role         Role     @default(USER)
  passwordHash String
  createdAt    DateTime @default(now())
  updatedAt    DateTime @updatedAt
  auditLogs    AuditLog[]
}

enum Role { ADMIN USER }

model Customer {
  id         String   @id @default(cuid())
  name       String
  contact    String?
  email      String?
  phone      String?
  address1   String?
  city       String?
  state      String?   @default("FL")
  postalCode String?
  packages   PermitPackage[]
  createdAt  DateTime  @default(now())
  updatedAt  DateTime  @updatedAt
}

model Contractor {
  id           String   @id @default(cuid())
  companyName  String
  licenseNo    String?
  insuranceDoc String?
  email        String?
  phone        String?
  packages     PermitPackage[]
  createdAt    DateTime  @default(now())
  updatedAt    DateTime  @updatedAt
}

model County {
  id        Int      @id
  name      String   @unique
  checklists ChecklistTemplate[]
}

model PermitType {
  id    Int    @id
  code  String @unique
  label String
  templates PDFTemplate[]
}

model SiteAddress {
  id         String  @id @default(cuid())
  address1   String
  city       String
  countyId   Int
  county     County  @relation(fields: [countyId], references: [id])
  lat        Float?
  lng        Float?
}

model PermitPackage {
  id            String   @id @default(cuid())
  number        String?  @unique
  customerId    String
  contractorId  String?
  siteId        String
  permitTypeId  Int
  status        PackageStatus @default(DRAFT)
  priority      Int @default(0)
  dueDate       DateTime?
  notes         String?
  createdById   String
  updatedById   String?
  createdAt     DateTime @default(now())
  updatedAt     DateTime @updatedAt

  customer      Customer     @relation(fields: [customerId], references: [id])
  contractor    Contractor?  @relation(fields: [contractorId], references: [id])
  site          SiteAddress  @relation(fields: [siteId], references: [id])
  permitType    PermitType   @relation(fields: [permitTypeId], references: [id])

  checklistItems PackageChecklistItem[]
  documents      Document[]
  filledPdfs     FilledPdf[]
  auditLogs      AuditLog[]
}

enum PackageStatus { DRAFT IN_REVIEW SUBMITTED APPROVED REJECTED CLOSED }

model ChecklistTemplate {
  id           String  @id @default(cuid())
  countyId     Int
  permitTypeId Int
  title        String
  order        Int      @default(0)
  items        ChecklistItem[]
  county       County   @relation(fields: [countyId], references: [id])
  permitType   PermitType @relation(fields: [permitTypeId], references: [id])

  @@unique([countyId, permitTypeId, title])
}

model ChecklistItem {
  id         String @id @default(cuid())
  templateId String
  label      String
  required   Boolean @default(true)
  order      Int     @default(0)
  template   ChecklistTemplate @relation(fields: [templateId], references: [id])
}

model PackageChecklistItem {
  id           String @id @default(cuid())
  packageId    String
  label        String
  required     Boolean @default(true)
  completed    Boolean @default(false)
  completedBy  String?
  completedAt  DateTime?
  order        Int     @default(0)
  package      PermitPackage @relation(fields: [packageId], references: [id])
}

model PDFTemplate {
  id           String @id @default(cuid())
  countyId     Int
  permitTypeId Int
  name         String
  version      String?
  filePath     String
  fieldMap     Json
  county       County     @relation(fields: [countyId], references: [id])
  permitType   PermitType @relation(fields: [permitTypeId], references: [id])

  @@unique([countyId, permitTypeId, name])
}

model FilledPdf {
  id          String @id @default(cuid())
  packageId   String
  templateId  String
  filePath    String
  signed      Boolean @default(false)
  createdAt   DateTime @default(now())
  package     PermitPackage @relation(fields: [packageId], references: [id])
  template    PDFTemplate   @relation(fields: [templateId], references: [id])
}

model Document {
  id         String @id @default(cuid())
  packageId  String
  name       String
  type       String
  filePath   String
  sizeBytes  Int
  uploadedBy String
  uploadedAt DateTime @default(now())
  package    PermitPackage @relation(fields: [packageId], references: [id])
}

model AuditLog {
  id        String   @id @default(cuid())
  userId    String
  packageId String?
  action    String
  details   Json?
  at        DateTime @default(now())
  user      User     @relation(fields: [userId], references: [id])
  package   PermitPackage? @relation(fields: [packageId], references: [id])
}
EOF

cat > apps/api/prisma/seed.ts <<'EOF'
import { PrismaClient } from '@prisma/client';
import bcrypt from 'bcryptjs';
const prisma = new PrismaClient();

const counties = [
  "Alachua","Baker","Bay","Bradford","Brevard","Broward","Calhoun","Charlotte","Citrus","Clay",
  "Collier","Columbia","DeSoto","Dixie","Duval","Escambia","Flagler","Franklin","Gadsden","Gilchrist",
  "Glades","Gulf","Hamilton","Hardee","Hendry","Hernando","Highlands","Hillsborough","Holmes","Indian River",
  "Jackson","Jefferson","Lafayette","Lake","Lee","Leon","Levy","Liberty","Madison","Manatee",
  "Marion","Martin","Miami-Dade","Monroe","Nassau","Okaloosa","Okeechobee","Orange","Osceola","Palm Beach",
  "Pasco","Pinellas","Polk","Putnam","Santa Rosa","Sarasota","Seminole","St. Johns","St. Lucie","Sumter",
  "Suwannee","Taylor","Union","Volusia","Wakulla","Walton","Washington"
];

const permitTypes = [
  { id: 1, code: 'BUILDING', label: 'Building' },
  { id: 2, code: 'ELECTRICAL', label: 'Electrical' },
  { id: 3, code: 'PLUMBING', label: 'Plumbing' },
  { id: 4, code: 'MECHANICAL', label: 'Mechanical' },
  { id: 5, code: 'ROOFING', label: 'Roofing' },
  { id: 6, code: 'MOBILE_HOME', label: 'Mobile Home' },
  { id: 7, code: 'MODULAR_HOME', label: 'Modular Home' }
];

async function main() {
  // admin user
  const hash = await bcrypt.hash('admin123!', 10);
  await prisma.user.upsert({
    where: { email: 'admin@local' },
    update: {},
    create: { email: 'admin@local', displayName: 'Admin', role: 'ADMIN', passwordHash: hash }
  });

  for (let i = 0; i < counties.length; i++) {
    await prisma.county.upsert({ where: { id: i+1 }, update: { name: counties[i] }, create: { id: i+1, name: counties[i] }});
  }
  for (const pt of permitTypes) {
    await prisma.permitType.upsert({
      where: { code: pt.code }, update: { label: pt.label }, create: pt
    });
  }

  // Sample SFR checklists (Duval + Miami-Dade variants)
  async function seedChecklist(countyName: string, code: string, items: string[]) {
    const county = await prisma.county.findFirst({ where: { name: countyName }});
    const type = await prisma.permitType.findFirst({ where: { code }});
    if (!county || !type) return;
    const tpl = await prisma.checklistTemplate.create({
      data: { countyId: county.id, permitTypeId: type.id, title: 'Single Family Residence — Core Submittal', order: 0 }
    });
    await prisma.checklistItem.createMany({ data: items.map((label, i) => ({ templateId: tpl.id, label, order: i, required: true })) });
  }
  await seedChecklist('Duval', 'MOBILE_HOME', [
    'Application form','Site plan with utility connections','Tie-down/anchoring details','HUD label & data plate photos','Elevation cert (if flood zone)'
  ]);
  await seedChecklist('Miami-Dade', 'MODULAR_HOME', [
    'Application form','State approved modular plans','Site plan & foundation details','Wind design compliance (ASCE 7-16)','Notice of Commencement'
  ]);

  console.log('Seed complete: admin@local / admin123!');
}
main().finally(() => prisma.$disconnect());
EOF

mkdir -p apps/api/src/{auth,common,packages,pdf,prisma,checklist,notifications}
cat > apps/api/src/main.ts <<'EOF'
import 'reflect-metadata';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import * as cookieParser from 'cookie-parser';
import { ValidationPipe } from '@nestjs/common';
import { createServer } from 'http';
import { Server } from 'socket.io';

async function bootstrap() {
  const app = await NestFactory.create(AppModule);
  app.setGlobalPrefix('api');
  app.use(cookieParser());
  app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));

  const httpServer = createServer(app.getHttpAdapter().getInstance());
  const io = new Server(httpServer, { path: '/socket.io', cors: { origin: true, credentials: true }});
  app.use((req, _res, next) => { (req as any).io = io; next(); });

  const port = Number(process.env.PORT || 8080);
  await app.init();
  httpServer.listen(port, () => console.log(`API listening on :${port}`));
}
bootstrap();
EOF

cat > apps/api/src/app.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { PrismaModule } from './prisma/prisma.module';
import { AuthModule } from './auth/auth.module';
import { PackagesModule } from './packages/packages.module';
import { PdfModule } from './pdf/pdf.module';
import { ChecklistModule } from './checklist/checklist.module';
import { NotificationsModule } from './notifications/notifications.module';

@Module({
  imports: [PrismaModule, AuthModule, PackagesModule, PdfModule, ChecklistModule, NotificationsModule],
})
export class AppModule {}
EOF

# Prisma provider
cat > apps/api/src/prisma/prisma.module.ts <<'EOF'
import { Global, Module } from '@nestjs/common';
import { PrismaService } from './prisma.service';
@Global()
@Module({ providers: [PrismaService], exports: [PrismaService] })
export class PrismaModule {}
EOF

cat > apps/api/src/prisma/prisma.service.ts <<'EOF'
import { INestApplication, Injectable, OnModuleInit } from '@nestjs/common';
import { PrismaClient } from '@prisma/client';

@Injectable()
export class PrismaService extends PrismaClient implements OnModuleInit {
  async onModuleInit() { await this.$connect(); }
  async enableShutdownHooks(app: INestApplication) { this.$on('beforeExit', async () => { await app.close(); }); }
}
EOF

# Auth
cat > apps/api/src/auth/auth.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { AuthService } from './auth.service';
import { AuthController } from './auth.controller';
@Module({ providers: [AuthService], controllers: [AuthController], exports: [AuthService] })
export class AuthModule {}
EOF

cat > apps/api/src/auth/auth.service.ts <<'EOF'
import { Injectable, UnauthorizedException } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import * as jwt from 'jsonwebtoken';
import * as bcrypt from 'bcryptjs';

@Injectable()
export class AuthService {
  constructor(private db: PrismaService) {}
  async login(email: string, password: string) {
    const user = await this.db.user.findUnique({ where: { email }});
    if (!user) throw new UnauthorizedException('Invalid credentials');
    const ok = await bcrypt.compare(password, user.passwordHash);
    if (!ok) throw new UnauthorizedException('Invalid credentials');
    const token = jwt.sign({ sub: user.id, role: user.role, email: user.email }, process.env.JWT_SECRET || 'dev', { expiresIn: '7d' });
    return { token, user: { id: user.id, email: user.email, displayName: user.displayName, role: user.role } };
  }
  async verify(token?: string) {
    if (!token) return null;
    try { return jwt.verify(token, process.env.JWT_SECRET || 'dev') as any; }
    catch { return null; }
  }
}
EOF

cat > apps/api/src/auth/auth.controller.ts <<'EOF'
import { Controller, Post, Body, Res, Get, Req } from '@nestjs/common';
import { AuthService } from './auth.service';
import { Response, Request } from 'express';

@Controller('auth')
export class AuthController {
  constructor(private svc: AuthService) {}
  @Post('login')
  async login(@Body() dto: { email: string; password: string }, @Res({ passthrough: true }) res: Response) {
    const { token, user } = await this.svc.login(dto.email, dto.password);
    res.cookie('token', token, { httpOnly: true, sameSite: 'lax', secure: false, maxAge: 7*24*3600*1000 });
    return { user };
  }
  @Post('logout')
  logout(@Res({ passthrough: true }) res: Response) { res.clearCookie('token'); return { ok: true }; }
  @Get('me')
  async me(@Req() req: Request) {
    const token = (req as any).cookies?.token;
    const payload = await this.svc.verify(token);
    return payload ? payload : { anonymous: true };
  }
}
EOF

cat > apps/api/src/common/auth.guard.ts <<'EOF'
import { CanActivate, ExecutionContext, Injectable, UnauthorizedException } from '@nestjs/common';
import { AuthService } from '../auth/auth.service';

@Injectable()
export class AuthGuard implements CanActivate {
  constructor(private auth: AuthService) {}
  async canActivate(ctx: ExecutionContext) {
    const req = ctx.switchToHttp().getRequest();
    const token = req.cookies?.token;
    const payload = await this.auth.verify(token);
    if (!payload) throw new UnauthorizedException();
    req.user = payload;
    return true;
  }
}
EOF

cat > apps/api/src/auth/roles.guard.ts <<'EOF'
import { CanActivate, ExecutionContext, ForbiddenException, Injectable } from '@nestjs/common';
@Injectable()
export class RolesGuard implements CanActivate {
  constructor(private roles: ('ADMIN'|'USER')[]) {}
  canActivate(ctx: ExecutionContext) {
    const req = ctx.switchToHttp().getRequest();
    if (!req.user) throw new ForbiddenException('Not authenticated');
    if (this.roles.includes(req.user.role)) return true;
    throw new ForbiddenException('Insufficient role');
  }
}
EOF

# Notifications
cat > apps/api/src/notifications/notifications.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { Mailer } from './sender.service';
@Module({ providers: [Mailer], exports: [Mailer] })
export class NotificationsModule {}
EOF

cat > apps/api/src/notifications/sender.service.ts <<'EOF'
import { Injectable } from '@nestjs/common';
import nodemailer from 'nodemailer';

@Injectable()
export class Mailer {
  private transporter = nodemailer.createTransport({
    host: process.env.SMTP_HOST,
    port: Number(process.env.SMTP_PORT || 587),
    secure: false,
    auth: process.env.SMTP_USER ? { user: process.env.SMTP_USER, pass: process.env.SMTP_PASS } : undefined
  });
  async send(to: string, subject: string, html: string, text?: string) {
    if (!process.env.SMTP_HOST) return;
    await this.transporter.sendMail({ from: process.env.SMTP_FROM || process.env.SMTP_USER, to, subject, html, text });
  }
}
EOF

# Packages
cat > apps/api/src/packages/packages.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { PackagesService } from './packages.service';
import { PackagesController } from './packages.controller';
@Module({ providers: [PackagesService], controllers: [PackagesController] })
export class PackagesModule {}
EOF

cat > apps/api/src/packages/packages.service.ts <<'EOF'
import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';

@Injectable()
export class PackagesService {
  constructor(private db: PrismaService) {}
  async search(q: any) {
    const term = q.q?.trim();
    return this.db.permitPackage.findMany({
      where: {
        AND: [
          q.status ? { status: q.status } : {},
          q.permitTypeId ? { permitTypeId: Number(q.permitTypeId) } : {},
          q.countyId ? { site: { countyId: Number(q.countyId) } } : {},
          term ? {
            OR: [
              { customer: { name: { contains: term, mode: 'insensitive' } } },
              { site: { address1: { contains: term, mode: 'insensitive' } } }
            ]
          } : {}
        ]
      },
      include: { customer: true, site: true, permitType: true },
      orderBy: { updatedAt: 'desc' },
      take: Math.min(Number(q.take ?? 50), 100)
    });
  }
  async create(dto: any) {
    // expects customerId, siteId, permitTypeId
    return this.db.permitPackage.create({ data: dto });
  }
  async get(id: string) {
    return this.db.permitPackage.findUnique({
      where: { id },
      include: { customer: true, contractor: true, site: true, checklistItems: true, filledPdfs: true, documents: true }
    });
  }
  async setStatus(id: string, status: string) {
    return this.db.permitPackage.update({ where: { id }, data: { status } });
  }
}
EOF

cat > apps/api/src/packages/packages.controller.ts <<'EOF'
import { Controller, Get, Post, Param, Body, Query, Patch, UseGuards } from '@nestjs/common';
import { PackagesService } from './packages.service';
import { AuthGuard } from '../common/auth.guard';

@Controller('packages')
@UseGuards(AuthGuard)
export class PackagesController {
  constructor(private svc: PackagesService) {}

  @Get()
  list(@Query() q: any) { return this.svc.search(q); }

  @Post()
  create(@Body() dto: any) { return this.svc.create(dto); }

  @Get(':id')
  get(@Param('id') id: string) { return this.svc.get(id); }

  @Patch(':id/status')
  setStatus(@Param('id') id: string, @Body() dto: { status: string }) {
    return this.svc.setStatus(id, dto.status);
  }
}
EOF

# PDF
cat > apps/api/src/pdf/pdf.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { PdfService } from './pdf.service';
import { PdfController } from './pdf.controller';
@Module({ providers: [PdfService], controllers: [PdfController], exports: [PdfService] })
export class PdfModule {}
EOF

cat > apps/api/src/pdf/pdf.service.ts <<'EOF'
import { Injectable, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import { PDFDocument } from 'pdf-lib';
import * as fs from 'node:fs/promises';
import * as path from 'node:path';

@Injectable()
export class PdfService {
  constructor(private db: PrismaService) {}
  private root() { return process.env.FILE_ROOT || '/srv/permit-data'; }

  async fill(packageId: string, templateId: string, flatten = true) {
    const pkg = await this.db.permitPackage.findUnique({
      where: { id: packageId },
      include: { customer: true, contractor: true, site: { include: { county: true } } }
    });
    if (!pkg) throw new NotFoundException('Package not found');
    const tpl = await this.db.pDFTemplate.findUnique({ where: { id: templateId }});
    if (!tpl) throw new NotFoundException('Template not found');

    const bytes = await fs.readFile(tpl.filePath);
    const pdfDoc = await PDFDocument.load(bytes);
    const form = pdfDoc.getForm();

    const ctx: Record<string, any> = { pkg, customer: pkg.customer, contractor: pkg.contractor, site: pkg.site, county: pkg.site.county };
    const map = tpl.fieldMap as Record<string, string>;
    for (const [field, key] of Object.entries(map)) {
      let f; try { f = form.getField(field); } catch { continue; }
      const val = key.split('.').reduce((o, k) => (o ? o[k] : undefined), ctx);
      // @ts-ignore
      if (typeof f.setText === 'function') f.setText(String(val ?? ''));
      // @ts-ignore
      else if (typeof f.check === 'function') (val ? f.check() : f.uncheck());
    }
    if (flatten) form.flatten();

    const outDir = path.join(this.root(), 'filled', packageId);
    await fs.mkdir(outDir, { recursive: true });
    const outPath = path.join(outDir, `${Date.now()}--${tpl.name}.pdf`);
    await fs.writeFile(outPath, await pdfDoc.save());

    return this.db.filledPdf.create({ data: { packageId, templateId, filePath: outPath } });
  }
}
EOF

cat > apps/api/src/pdf/pdf.controller.ts <<'EOF'
import { Controller, Post, Param, Query, UseGuards } from '@nestjs/common';
import { PdfService } from './pdf.service';
import { AuthGuard } from '../common/auth.guard';

@Controller()
@UseGuards(AuthGuard)
export class PdfController {
  constructor(private svc: PdfService) {}
  @Post('packages/:id/fill-pdf/:templateId')
  fill(@Param('id') id: string, @Param('templateId') templateId: string, @Query('flatten') flatten = 'true') {
    return this.svc.fill(id, templateId, flatten !== 'false');
  }
}
EOF

# Checklist admin
cat > apps/api/src/checklist/checklist.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { ChecklistService } from './checklist.service';
import { ChecklistAdminController } from './checklist.controller';
@Module({ providers: [ChecklistService], controllers: [ChecklistAdminController] })
export class ChecklistModule {}
EOF

cat > apps/api/src/checklist/checklist.service.ts <<'EOF'
import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';

@Injectable()
export class ChecklistService {
  constructor(private db: PrismaService) {}
  async import(payload: any) {
    const county = await this.db.county.findFirst({ where: { name: payload.county }});
    const type = await this.db.permitType.findFirst({ where: { code: payload.permitType }});
    if (!county || !type) throw new Error('Bad county or permitType');
    await this.db.checklistTemplate.deleteMany({ where: { countyId: county.id, permitTypeId: type.id }});
    for (const t of payload.templates) {
      const tpl = await this.db.checklistTemplate.create({ data: { countyId: county.id, permitTypeId: type.id, title: t.title, order: t.order ?? 0 }});
      await this.db.checklistItem.createMany({
        data: t.items.map((i: any, idx: number) => ({ templateId: tpl.id, label: i.label, required: i.required ?? true, order: i.order ?? idx }))
      });
    }
    return { ok: true };
  }
  async export(countyName: string, permitTypeCode: string) {
    const county = await this.db.county.findFirst({ where: { name: countyName }});
    const type = await this.db.permitType.findFirst({ where: { code: permitTypeCode }});
    if (!county || !type) throw new Error('Bad county or permitType');
    const tpls = await this.db.checklistTemplate.findMany({ where: { countyId: county.id, permitTypeId: type.id }, include: { items: true }, orderBy: { order: 'asc' }});
    return { version: 1, county: county.name, permitType: type.code, templates: tpls.map(t => ({ title: t.title, order: t.order, items: t.items.sort((a,b)=>a.order-b.order).map(i => ({ label: i.label, required: i.required, order: i.order })) })) };
  }
}
EOF

cat > apps/api/src/checklist/checklist.controller.ts <<'EOF'
import { Controller, Post, Body, UseGuards } from '@nestjs/common';
import { ChecklistService } from './checklist.service';
import { AuthGuard } from '../common/auth.guard';
import { RolesGuard } from '../auth/roles.guard';

@Controller('admin/checklists')
@UseGuards(AuthGuard, new RolesGuard(['ADMIN']))
export class ChecklistAdminController {
  constructor(private svc: ChecklistService) {}
  @Post('import') import(@Body() payload: any) { return this.svc.import(payload); }
  @Post('export') export(@Body() q: { county: string; permitType: string }) { return this.svc.export(q.county, q.permitType); }
}
EOF

# API Dockerfile
cat > apps/api/Dockerfile <<'EOF'
FROM node:20-bookworm-slim as deps
WORKDIR /app
COPY package.json package-lock.json* ../.. /app/
RUN npm ci --include-workspace-root && npm -w apps/api run prisma:gen

FROM node:20-bookworm-slim as build
WORKDIR /app
COPY --from=deps /app /app
WORKDIR /app/apps/api
RUN npm run build

FROM node:20-bookworm-slim
WORKDIR /app/apps/api
ENV NODE_ENV=production
COPY --from=build /app/apps/api/dist ./dist
COPY --from=build /app/apps/api/package.json ./package.json
COPY --from=deps /app/node_modules /app/node_modules
COPY --from=deps /app/apps/api/node_modules ./node_modules
EXPOSE 8080
CMD ["node","dist/main.js"]
EOF

# ----------------------------
# WEB (React + Vite + TS)
# ----------------------------
cat > apps/web/package.json <<'EOF'
{
  "name": "permit-web",
  "private": true,
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview --host 0.0.0.0 --port 5173",
    "lint": "echo \"(add ESLint later)\"",
    "format": "echo \"(add Prettier later)\""
  },
  "dependencies": {
    "react": "^19.0.0",
    "react-dom": "^19.0.0",
    "react-router-dom": "^6.26.2",
    "@tanstack/react-query": "^5.85.0",
    "react-pdf": "^10.1.0",
    "socket.io-client": "^4.8.1"
  },
  "devDependencies": {
    "vite": "^7.1.0",
    "@types/react": "^18.3.3",
    "@types/react-dom": "^18.3.0",
    "typescript": "^5.5.4"
  }
}
EOF

cat > apps/web/vite.config.ts <<'EOF'
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
export default defineConfig({
  plugins: [react()],
  server: { host: true, port: 5173, proxy: { '/api': 'http://localhost:8080', '/socket.io': 'http://localhost:8080' } }
})
EOF

mkdir -p apps/web/src/routes apps/web/src/components
cat > apps/web/index.html <<'EOF'
<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
    <title>Permit Manager</title>
  </head>
  <body>
    <div id="root"></div>
    <script type="module" src="/src/main.tsx"></script>
  </body>
</html>
EOF

cat > apps/web/src/main.tsx <<'EOF'
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { createBrowserRouter, RouterProvider } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import App from './App';
import Packages from './routes/Packages';
import PackageDetail from './routes/PackageDetail';
import PdfMapper from './routes/PdfMapper';

const router = createBrowserRouter([
  { path: '/', element: <App/>, children: [
    { index: true, element: <Packages/> },
    { path: 'packages/:id', element: <PackageDetail/> },
    { path: 'templates/:id/map', element: <PdfMapper/> }
  ]}
]);

const qc = new QueryClient();
createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={qc}>
      <RouterProvider router={router}/>
    </QueryClientProvider>
  </StrictMode>
);
EOF

cat > apps/web/src/App.tsx <<'EOF'
import { Outlet, Link } from 'react-router-dom';
export default function App() {
  return (
    <div style={{padding:20}}>
      <header style={{display:'flex',gap:16,alignItems:'center',marginBottom:12}}>
        <h3 style={{margin:0}}>Permit Manager</h3>
        <Link to="/">Packages</Link>
      </header>
      <Outlet/>
    </div>
  );
}
EOF

cat > apps/web/src/lib.ts <<'EOF'
export const API = (import.meta.env.VITE_API_BASE_URL || '/api');
export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${API}${path}`, { credentials: 'include', headers: { 'Content-Type': 'application/json' }, ...init });
  if (!res.ok) throw new Error(await res.text());
  return res.json();
}
EOF

cat > apps/web/src/routes/Packages.tsx <<'EOF'
import { useQuery } from '@tanstack/react-query';
import { api } from '../lib';
import { useState } from 'react';

export default function Packages() {
  const [q, setQ] = useState(''); const [status, setStatus] = useState('');
  const { data, isLoading } = useQuery({
    queryKey: ['packages', q, status],
    queryFn: () => api(`/packages?q=${encodeURIComponent(q)}&status=${status}`)
  });
  return (
    <div>
      <div style={{display:'flex', gap:8, marginBottom:8}}>
        <input placeholder="Search name or address" value={q} onChange={e=>setQ(e.target.value)}/>
        <select value={status} onChange={e=>setStatus(e.target.value)}>
          <option value="">All statuses</option>
          {['DRAFT','IN_REVIEW','SUBMITTED','APPROVED','REJECTED','CLOSED'].map(s=><option key={s} value={s}>{s}</option>)}
        </select>
      </div>
      {isLoading ? 'Loading…' : (
        <table>
          <thead><tr><th>Customer</th><th>Address</th><th>Type</th><th>Status</th></tr></thead>
          <tbody>
            {data?.map((p:any)=>(
              <tr key={p.id} onClick={()=>location.assign(`/packages/${p.id}`)} style={{cursor:'pointer'}}>
                <td>{p.customer?.name}</td>
                <td>{p.site?.address1}</td>
                <td>{p.permitType?.label}</td>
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

cat > apps/web/src/routes/PackageDetail.tsx <<'EOF'
import { useQuery } from '@tanstack/react-query';
import { api } from '../lib';
import { useParams } from 'react-router-dom';
export default function PackageDetail() {
  const { id } = useParams();
  const { data } = useQuery({ queryKey: ['pkg', id], queryFn: ()=> api(`/packages/${id}`)});
  if (!data) return <div>Loading…</div>;
  return (
    <div>
      <h2>{data.customer?.name} — {data.permitType?.label}</h2>
      <div>{data.site?.address1}, {data.site?.city}</div>
      <h3>Checklist</h3>
      <ul>{data.checklistItems?.sort((a:any,b:any)=>a.order-b.order).map((c:any)=> <li key={c.id}>{c.label}{c.required?' *':''}</li>)}</ul>
      <h3>Documents</h3>
      <ul>{data.documents?.map((d:any)=> <li key={d.id}>{d.name}</li>)}</ul>
    </div>
  );
}
EOF

cat > apps/web/src/routes/PdfMapper.tsx <<'EOF'
export default function PdfMapper() {
  return <div>PDF Mapper (coming online)</div>;
}
EOF

# WEB Dockerfile
cat > apps/web/Dockerfile <<'EOF'
FROM node:20-bookworm-slim as build
WORKDIR /app
COPY package.json package-lock.json* ../../package.json ../../package-lock.json* /app/
RUN npm ci --include-workspace-root
WORKDIR /app/apps/web
COPY . .
RUN npm run build

FROM caddy:2
COPY --from=build /app/apps/web/dist /srv
# Not used if running under the top-level Caddy; this image is still handy for standalone previews.
EOF

# ----------------------------
# Done
# ----------------------------
echo
echo "✅ Scaffolding complete."
echo "Next steps:"
echo "  1) Copy .env.example to .env and edit values."
echo "  2) mkdir -p /srv/permit-data/{templates,filled,attachments} && chown appropriately."
echo "  3) npm ci (root) -> builds workspaces, then run Prisma migrate + seed:"
echo "       npm -w apps/api run prisma:gen"
echo "       npx prisma migrate dev --schema apps/api/prisma/schema.prisma"
echo "       npm run seed"
echo "  4) Docker: cd infra && docker compose up -d --build"