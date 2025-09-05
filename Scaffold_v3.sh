#!/usr/bin/env bash
set -euo pipefail

echo ">>> Creating monorepo layout (idempotent)"
mkdir -p api/src/{auth,users,health,common,prisma,jurisdictions,templates,pdf,packages,attachments,search,audit,uploads,files} \
         api/prisma \
         web/src/{app,features/{auth,dashboard,packages/{list,create,detail,notes},jurisdictions,templates,pdf/{viewer},attachments},components,styles,types} \
         deploy

########################################
# Root .gitignore
########################################
cat > .gitignore <<'EOF'
node_modules/
dist/
.build/
.env
.DS_Store
coverage/
*.log
web/.env
api/.env
deploy/certs/
EOF

########################################
# DEPLOY: docker-compose + Caddy proxy
########################################
cat > deploy/docker-compose.yml <<'EOF'
version: "3.9"
services:
  postgres:
    image: postgres:16
    environment:
      POSTGRES_USER: permit
      POSTGRES_PASSWORD: permit
      POSTGRES_DB: permit
    volumes:
      - pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U permit"]
      interval: 10s
      retries: 10

  clamav:
    image: clamav/clamav:stable
    healthcheck:
      test: ["CMD-SHELL", "clamdscan --version || exit 1"]
      interval: 30s
      retries: 10

  yws:
    image: node:22-alpine
    command: sh -lc "npx y-websocket --port 1234"
    ports: ["1234:1234"]

  api:
    build: ../api
    env_file: ../api/.env
    depends_on:
      - postgres
      - clamav
    volumes:
      - files:/srv/permit-data
    ports:
      - "3000:3000"

  web:
    build: ../web
    ports:
      - "8080:80"

  proxy:
    image: caddy:2
    ports: ["80:80", "443:443"]
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddydata:/data
      - caddyconfig:/config
    depends_on: [api, web, yws]

volumes:
  pgdata: {}
  files: {}
  caddydata: {}
  caddyconfig: {}
EOF

cat > deploy/Caddyfile <<'EOF'
:80 {
  @api path /api* /files* /uploads*
  reverse_proxy @api api:3000
  reverse_proxy /ws* yws:1234
  reverse_proxy /* web:80
}
EOF

########################################
# API: package.json, tsconfig, Nest, Dockerfile, env
########################################
cat > api/package.json <<'EOF'
{
  "name": "permit-api",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "nest start --watch",
    "build": "nest build",
    "start": "node dist/main.js",
    "start:prod": "node dist/main.js",
    "prisma:generate": "prisma generate",
    "prisma:migrate": "prisma migrate dev",
    "prisma:deploy": "prisma migrate deploy",
    "seed": "node prisma/seed.js"
  },
  "dependencies": {
    "@fastify/helmet": "^12.5.1",
    "@nestjs/common": "^11.0.0",
    "@nestjs/config": "^4.0.0",
    "@nestjs/core": "^11.0.0",
    "@nestjs/jwt": "^11.0.0",
    "@nestjs/passport": "^11.0.0",
    "@nestjs/platform-fastify": "^11.0.0",
    "@prisma/client": "^6.0.0",
    "argon2": "^0.41.1",
    "class-transformer": "^0.5.1",
    "class-validator": "^0.15.0",
    "fastify": "^4.28.1",
    "jsonwebtoken": "^9.0.2",
    "multer": "^1.4.5-lts.1",
    "pdf-lib": "^1.17.1",
    "passport": "^0.7.0",
    "passport-jwt": "^4.0.1",
    "passport-local": "^1.0.0",
    "pino": "^9.5.0",
    "tus-node-server": "^2.0.0"
  },
  "devDependencies": {
    "@nestjs/cli": "^11.0.0",
    "@nestjs/schematics": "^11.0.0",
    "@nestjs/testing": "^11.0.0",
    "@types/jsonwebtoken": "^9.0.6",
    "@types/multer": "^1.4.11",
    "@types/node": "^22.5.4",
    "prisma": "^6.0.0",
    "ts-node": "^10.9.2",
    "typescript": "^5.5.4"
  }
}
EOF

cat > api/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "esnext",
    "target": "es2022",
    "declaration": true,
    "sourceMap": true,
    "outDir": "./dist",
    "moduleResolution": "bundler",
    "esModuleInterop": true,
    "strict": true,
    "skipLibCheck": true,
    "baseUrl": "./"
  }
}
EOF

cat > api/tsconfig.build.json <<'EOF'
{
  "extends": "./tsconfig.json",
  "exclude": ["node_modules", "dist", "test", "**/*spec.ts"]
}
EOF

cat > api/nest-cli.json <<'EOF'
{ "collection": "@nestjs/schematics", "sourceRoot": "src", "compilerOptions": { "tsConfigPath": "tsconfig.build.json" } }
EOF

cat > api/Dockerfile <<'EOF'
FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json* ./
RUN npm ci

FROM node:22-alpine AS build
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY . .
RUN npm run build

FROM node:22-alpine
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/dist ./dist
COPY --from=build /app/prisma ./prisma
COPY --from=build /app/package.json ./package.json
CMD ["node", "dist/main.js"]
EOF

cat > api/.env.example <<'EOF'
DATABASE_URL=postgresql://permit:permit@postgres:5432/permit
PORT=3000
JWT_SECRET=change-me
JWT_ACCESS_TTL=15m
JWT_REFRESH_TTL=7d
FILE_ROOT=/srv/permit-data
MAX_UPLOAD_MB=150
CLAMD_HOST=clamav
CLAMD_PORT=3310
EOF

########################################
# API: main bootstrap + app.module + health
########################################
cat > api/src/main.ts <<'EOF'
import { FastifyAdapter, NestFastifyApplication } from '@nestjs/platform-fastify';
import { Logger, ValidationPipe } from '@nestjs/common';
import { AppModule } from './app.module.js';
import helmet from '@fastify/helmet';
import { NestFactory } from '@nestjs/core';

async function bootstrap() {
  const app = await NestFactory.create<NestFastifyApplication>(
    AppModule,
    new FastifyAdapter({ logger: true }),
  );

  await app.register(helmet, {
    contentSecurityPolicy: {
      directives: {
        defaultSrc: ["'self'"],
        connectSrc: ["'self'"],
        scriptSrc: ["'self'", "blob:"],
        workerSrc: ["'self'", "blob:"],
        imgSrc: ["'self'", "data:"],
        styleSrc: ["'self'", "'unsafe-inline'"]
      }
    }
  });

  app.setGlobalPrefix('api');
  app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));

  const port = Number(process.env.PORT ?? 3000);
  await app.listen({ port, host: '0.0.0.0' });
  Logger.log(`API listening on :${port}`);
}
bootstrap();
EOF

# AppModule (we'll rewrite after creating modules)
cat > api/src/app.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { ConfigModule } from '@nestjs/config';
import { HealthModule } from './health/health.module.js';
import { PrismaModule } from './prisma/prisma.module.js';
import { AuthModule } from './auth/auth.module.js';
import { JurisdictionsModule } from './jurisdictions/jurisdictions.module.js';
import { UploadsModule } from './uploads/uploads.module.js';
import { FilesModule } from './files/files.module.js';
import { PdfModule } from './pdf/pdf.module.js';
import { TemplatesModule } from './templates/templates.module.js';

@Module({
  imports: [
    ConfigModule.forRoot({ isGlobal: true, envFilePath: '.env' }),
    PrismaModule,
    HealthModule,
    AuthModule,
    JurisdictionsModule,
    UploadsModule,
    FilesModule,
    PdfModule,
    TemplatesModule
  ],
})
export class AppModule {}
EOF

cat > api/src/health/health.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { HealthController } from './health.controller.js';
@Module({ controllers: [HealthController] })
export class HealthModule {}
EOF

cat > api/src/health/health.controller.ts <<'EOF'
import { Controller, Get } from '@nestjs/common';
@Controller('healthz')
export class HealthController {
  @Get() check() { return { ok: true, ts: new Date().toISOString() }; }
}
EOF

########################################
# API: Prisma (schema + module + service + seed)
########################################
cat > api/prisma/schema.prisma <<'EOF'
datasource db { provider = "postgresql"; url = env("DATABASE_URL") }
generator client { provider = "prisma-client-js" }

model User {
  id          String   @id @default(uuid())
  email       String   @unique
  passwordPHC String
  role        Role     @default(USER)
  createdAt   DateTime @default(now())
  updatedAt   DateTime @updatedAt
  audit       AuditLog[]
}

enum Role { ADMIN USER }

model Jurisdiction {
  id        String   @id @default(uuid())
  name      String
  state     String   @default("FL")
  level     JurisdictionLevel
  parentId  String?  @db.Uuid
  parent    Jurisdiction? @relation("Parent", fields: [parentId], references: [id])
  children  Jurisdiction[] @relation("Parent")
  active    Boolean  @default(true)
  jpts      JurisdictionPermitType[]

  @@unique([name, state, level], name: "name_state_level")
}

enum JurisdictionLevel { STATE COUNTY CITY }

model PermitType {
  id     String @id @default(uuid())
  code   String @unique
  label  String
  active Boolean @default(true)
  jpts   JurisdictionPermitType[]
}

model JurisdictionPermitType {
  id              String @id @default(uuid())
  jurisdictionId  String
  permitTypeId    String
  versionInt      Int    @default(1)
  active          Boolean @default(true)
  jurisdiction    Jurisdiction @relation(fields: [jurisdictionId], references: [id])
  permitType      PermitType   @relation(fields: [permitTypeId], references: [id])
  checklistItems  JptChecklistItem[]
  templates       PdfTemplate[]
  packages        Package[]

  @@unique([jurisdictionId, permitTypeId])
}

model ChecklistItem {
  id                 String @id @default(uuid())
  code               String @unique
  label              String
  category           ChecklistCategory
  isRequiredDefault  Boolean @default(false)
  jptLinks           JptChecklistItem[]
}

enum ChecklistCategory { DOCUMENT PHOTO FEE SIGNATURE INSPECTION }

model JptChecklistItem {
  id               String @id @default(uuid())
  jptId            String
  checklistItemId  String
  isRequired       Boolean @default(false)
  conditionalExpr  Json?
  ordering         Int    @default(0)
  notesAdmin       String?
  jpt              JurisdictionPermitType @relation(fields: [jptId], references: [id])
  checklistItem    ChecklistItem          @relation(fields: [checklistItemId], references: [id])
  packageItems     PackageChecklistItem[]

  @@unique([jptId, checklistItemId])
}

model PdfTemplate {
  id             String @id @default(uuid())
  jptId          String
  name           String
  storageUri     String
  sha256         String
  acroFieldsJson Json
  version        Int    @default(1)
  active         Boolean @default(true)
  fieldMaps      PdfFieldMap[]
  jpt            JurisdictionPermitType @relation(fields: [jptId], references: [id])
}

model PdfFieldMap {
  id             String @id @default(uuid())
  pdfTemplateId  String
  fieldName      String
  sourcePath     String
  transformFn    String?
  template       PdfTemplate @relation(fields: [pdfTemplateId], references: [id])
}

model Customer {
  id        String   @id @default(uuid())
  name      String
  email     String?
  phone     String?
  address1  String?
  address2  String?
  city      String?
  state     String?  @default("FL")
  zip       String?
  createdAt DateTime @default(now())
}

model Contractor {
  id        String   @id @default(uuid())
  name      String
  licenseNo String?
  email     String?
  phone     String?
  address1  String?
  city      String?
  state     String?  @default("FL")
  zip       String?
  createdAt DateTime @default(now())
}

model Package {
  id               String   @id @default(uuid())
  customerId       String
  contractorId     String
  jptId            String
  status           PackageStatus
  assigneeUserId   String?
  dueDate          DateTime?
  createdBy        String
  createdAt        DateTime @default(now())
  jpt              JurisdictionPermitType @relation(fields: [jptId], references: [id])
  checklist        PackageChecklistItem[]
  attachments      Attachment[]
}

enum PackageStatus { DRAFT IN_REVIEW SUBMITTED APPROVED REJECTED ON_HOLD }

model PackageChecklistItem {
  id                   String @id @default(uuid())
  packageId            String
  jptChecklistItemId   String
  status               PciStatus @default(PENDING)
  fulfilledBy          String?
  fulfilledAt          DateTime?
  evidenceUri          String?
  notes                String?
  package              Package @relation(fields: [packageId], references: [id])
  jptChecklistItem     JptChecklistItem @relation(fields: [jptChecklistItemId], references: [id])

  @@unique([packageId, jptChecklistItemId])
}

enum PciStatus { PENDING FULFILLED WAIVED }

model Attachment {
  id           String @id @default(uuid())
  packageId    String
  kind         AttachmentKind
  filename     String
  storageUri   String
  sizeBytes    Int
  uploadedBy   String
  uploadedAt   DateTime @default(now())
  virusStatus  VirusStatus @default(CLEAN)
  package      Package @relation(fields: [packageId], references: [id])
}

enum AttachmentKind { PHOTO DOC } 
enum VirusStatus { CLEAN SUSPECT INFECTED }

model AuditLog {
  id           String @id @default(uuid())
  actorUserId  String
  entityType   String
  entityId     String
  action       String
  diffJson     Json?
  at           DateTime @default(now())
}
EOF

cat > api/src/prisma/prisma.module.ts <<'EOF'
import { Global, Module } from '@nestjs/common';
import { PrismaService } from './prisma.service.js';
@Global() @Module({ providers: [PrismaService], exports: [PrismaService] })
export class PrismaModule {}
EOF

cat > api/src/prisma/prisma.service.ts <<'EOF'
import { INestApplication, Injectable, OnModuleInit } from '@nestjs/common';
import { PrismaClient } from '@prisma/client';
@Injectable()
export class PrismaService extends PrismaClient implements OnModuleInit {
  async onModuleInit() { await this.$connect(); }
  async enableShutdownHooks(app: INestApplication) { this.$on('beforeExit', async () => { await app.close(); }); }
}
EOF

cat > api/prisma/seed.js <<'EOF'
import { createRequire } from 'module'; const require = createRequire(import.meta.url);
const { PrismaClient, Role, JurisdictionLevel } = require('@prisma/client');
const argon2 = require('argon2');
const prisma = new PrismaClient();
const FL_COUNTIES = ["Alachua","Baker","Bay","Bradford","Brevard","Broward","Calhoun","Charlotte","Citrus","Clay","Collier","Columbia","DeSoto","Dixie","Duval","Escambia","Flagler","Franklin","Gadsden","Gilchrist","Glades","Gulf","Hamilton","Hardee","Hendry","Hernando","Highlands","Hillsborough","Holmes","Indian River","Jackson","Jefferson","Lafayette","Lake","Lee","Leon","Levy","Liberty","Madison","Manatee","Marion","Martin","Miami-Dade","Monroe","Nassau","Okaloosa","Okeechobee","Orange","Osceola","Palm Beach","Pasco","Pinellas","Polk","Putnam","St. Johns","St. Lucie","Santa Rosa","Sarasota","Seminole","Sumter","Suwannee","Taylor","Union","Volusia","Wakulla","Walton","Washington"];
async function main() {
  const phc = await argon2.hash('admin123', { type: argon2.argon2id });
  await prisma.user.upsert({ where: { email: 'admin@local' }, update: {}, create: { email: 'admin@local', passwordPHC: phc, role: Role.ADMIN }});
  for (const name of FL_COUNTIES) {
    await prisma.jurisdiction.upsert({ where: { name_state_level: { name, state: 'FL', level: JurisdictionLevel.COUNTY } }, update: {}, create: { name, state: 'FL', level: JurisdictionLevel.COUNTY } });
  }
  const types = [{ code: "BUILDING", label: "Building" },{ code: "ELECTRICAL", label: "Electrical" },{ code: "MECHANICAL", label: "Mechanical" },{ code: "PLUMBING", label: "Plumbing" },{ code: "ROOFING", label: "Roofing" },{ code: "POOL", label: "Pool" },{ code: "FENCE", label: "Fence" },{ code: "DEMOLITION", label: "Demolition" },{ code: "SOLAR", label: "Solar" },{ code: "MOBILE_HOME", label: "Mobile Home" },{ code: "MODULAR_HOME", label: "Modular Home" }];
  await prisma.permitType.createMany({ data: types, skipDuplicates: true });
  const items = [{ code: "APP_FORM", label: "Application Form", category: "DOCUMENT" },{ code: "SITE_PLAN", label: "Site Plan", category: "DOCUMENT" },{ code: "PROOF_OF_OWNERSHIP", label: "Proof of Ownership", category: "DOCUMENT" },{ code: "CONTRACTOR_LICENSE", label: "Contractor License", category: "DOCUMENT" },{ code: "INSURANCE_CERT", label: "Insurance Certificate", category: "DOCUMENT" },{ code: "OWNER_BUILDER_AFFIDAVIT", label: "Owner-Builder Affidavit", category: "DOCUMENT" },{ code: "MOBILE_HOME_TIE_DOWN_CERT", label: "Tie-Down Certification", category: "DOCUMENT" },{ code: "FOUNDATION_PLAN", label: "Foundation Plan", category: "DOCUMENT" },{ code: "HUD_LABEL_PHOTO", label: "HUD Label Photo", category: "PHOTO" },{ code: "FEE_PAID", label: "Fees Paid", category: "FEE" },{ code: "APPLICANT_SIGNATURE", label: "Applicant Signature", category: "SIGNATURE" }];
  for (const it of items) { await prisma.checklistItem.upsert({ where: { code: it.code }, update: {}, create: { ...it, isRequiredDefault: false } }); }
  const ptMobile = await prisma.permitType.findUnique({ where: { code: 'MOBILE_HOME' } });
  const ptMod = await prisma.permitType.findUnique({ where: { code: 'MODULAR_HOME' } });
  const counties = await prisma.jurisdiction.findMany({ where: { level: JurisdictionLevel.COUNTY } });
  for (const c of counties) {
    for (const pt of [ptMobile, ptMod]) {
      await prisma.jurisdictionPermitType.upsert({ where: { jurisdictionId_permitTypeId: { jurisdictionId: c.id, permitTypeId: pt.id } }, update: {}, create: { jurisdictionId: c.id, permitTypeId: pt.id } });
    }
  }
}
main().then(()=>console.log('Seed complete')).catch(e=>{console.error(e);process.exit(1)}).finally(()=>prisma.$disconnect());
EOF

########################################
# API: Auth (local login + JWT)
########################################
cat > api/src/auth/auth.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { JwtModule } from '@nestjs/jwt';
import { AuthService } from './auth.service.js';
import { AuthController } from './auth.controller.js';
import { PrismaModule } from '../prisma/prisma.module.js';

@Module({
  imports: [
    PrismaModule,
    JwtModule.registerAsync({
      useFactory: () => ({
        secret: process.env.JWT_SECRET || 'dev-secret',
        signOptions: { expiresIn: process.env.JWT_ACCESS_TTL || '15m' }
      })
    })
  ],
  providers: [AuthService],
  controllers: [AuthController]
})
export class AuthModule {}
EOF

cat > api/src/auth/auth.service.ts <<'EOF'
import { Injectable, UnauthorizedException } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service.js';
import { JwtService } from '@nestjs/jwt';
import * as argon2 from 'argon2';

@Injectable()
export class AuthService {
  constructor(private prisma: PrismaService, private jwt: JwtService) {}
  async login(email: string, password: string) {
    const user = await this.prisma.user.findUnique({ where: { email } });
    if (!user) throw new UnauthorizedException('Invalid credentials');
    const ok = await argon2.verify(user.passwordPHC, password);
    if (!ok) throw new UnauthorizedException('Invalid credentials');
    const accessToken = await this.jwt.signAsync({ sub: user.id, role: user.role, email: user.email });
    return { accessToken, user: { id: user.id, email: user.email, role: user.role } };
  }
}
EOF

cat > api/src/auth/auth.controller.ts <<'EOF'
import { Body, Controller, Post } from '@nestjs/common';
class LoginDto { email!: string; password!: string; }
@Controller('auth')
export class AuthController {
  constructor(private service: any) {}
  @Post('login') async login(@Body() dto: LoginDto) { return this.service.login(dto.email, dto.password); }
}
EOF

########################################
# API: Jurisdictions (read-only)
########################################
cat > api/src/jurisdictions/jurisdictions.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { JurisdictionsController } from './jurisdictions.controller.js';
import { PrismaModule } from '../prisma/prisma.module.js';
@Module({ imports: [PrismaModule], controllers: [JurisdictionsController] })
export class JurisdictionsModule {}
EOF

cat > api/src/jurisdictions/jurisdictions.controller.ts <<'EOF'
import { Controller, Get, Query } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service.js';
@Controller('jurisdictions')
export class JurisdictionsController {
  constructor(private prisma: PrismaService) {}
  @Get()
  list(@Query('state') state = 'FL', @Query('level') level?: string, @Query('parentId') parentId?: string) {
    return this.prisma.jurisdiction.findMany({
      where: { state, ...(level ? { level } : {}), ...(parentId ? { parentId } : {}) },
      orderBy: [{ level: 'asc' }, { name: 'asc' }]
    });
  }
}
EOF

########################################
# API: Uploads (tus) + finalize (ClamAV scan + move)
########################################
cat > api/src/uploads/uploads.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { UploadsController } from './uploads.controller.js';
import { UploadsService } from './uploads.service.js';
@Module({ controllers: [UploadsController], providers: [UploadsService], exports: [UploadsService] })
export class UploadsModule {}
EOF

cat > api/src/uploads/uploads.service.ts <<'EOF'
import { Injectable, Logger } from '@nestjs/common';
import { spawn } from 'node:child_process';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

@Injectable()
export class UploadsService {
  private readonly log = new Logger(UploadsService.name);
  FILE_ROOT = process.env.FILE_ROOT || '/srv/permit-data';
  TUS_DIR = path.join(this.FILE_ROOT, '.tus');
  ORIG_DIR = path.join(this.FILE_ROOT, 'originals');

  async ensureDirs() {
    await fs.mkdir(this.FILE_ROOT, { recursive: true });
    await fs.mkdir(this.TUS_DIR, { recursive: true });
    await fs.mkdir(this.ORIG_DIR, { recursive: true });
  }

  scanWithClamAV(filePath: string): Promise<boolean> {
    return new Promise((resolve, reject) => {
      const p = spawn('clamdscan', ['--no-summary', filePath]);
      p.on('error', reject);
      p.on('close', (code) => resolve(code === 0));
    });
  }

  async sha256(filePath: string): Promise<string> {
    const h = crypto.createHash('sha256');
    const data = await fs.readFile(filePath);
    h.update(data);
    return h.digest('hex');
  }

  async moveFromTus(fileId: string, metaFilename?: string) {
    await this.ensureDirs();
    const src = path.join(this.TUS_DIR, fileId);
    try { await fs.access(src); } catch { throw new Error('tus file not found'); }

    const clean = await this.scanWithClamAV(src);
    if (!clean) throw new Error('Virus detected');

    const stat = await fs.stat(src);
    const max = (Number(process.env.MAX_UPLOAD_MB || 150)) * 1024 * 1024;
    if (stat.size > max) throw new Error('File exceeds MAX_UPLOAD_MB');

    const base = metaFilename ? metaFilename.replace(/[^\w.\-]+/g, '_') : fileId;
    const dst = path.join(this.ORIG_DIR, `${crypto.randomUUID()}-${base}`);
    await fs.rename(src, dst);
    const hash = await this.sha256(dst);
    return { storageUri: `file://${dst}`, sizeBytes: stat.size, sha256: hash, filename: base };
  }
}
EOF

cat > api/src/uploads/uploads.controller.ts <<'EOF'
import { All, Body, Controller, Post, Req, Res } from '@nestjs/common';
import type { FastifyReply, FastifyRequest } from 'fastify';
import { UploadsService } from './uploads.service.js';
import { Server, FileStore } from 'tus-node-server';
import path from 'node:path';

@Controller()
export class UploadsController {
  private server: Server;
  constructor(private readonly svc: UploadsService) {
    this.server = new Server();
    const dir = path.join(process.env.FILE_ROOT || '/srv/permit-data', '.tus');
    this.server.datastore = new FileStore({ directory: dir });
  }

  @All('uploads/tus*')
  async tus(@Req() req: FastifyRequest, @Res() res: FastifyReply) {
    await this.svc.ensureDirs();
    return new Promise<void>((resolve) => {
      this.server.handle(req.raw, res.raw);
      res.raw.on('finish', () => resolve());
    });
  }

  @Post('uploads/finalize')
  async finalize(@Body() body: { fileId: string, filename?: string }) {
    if (!body?.fileId) throw new Error('fileId required');
    return this.svc.moveFromTus(body.fileId, body.filename);
  }
}
EOF

########################################
# API: Files (serve from FILE_ROOT under /files/*)
########################################
cat > api/src/files/files.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { FilesController } from './files.controller.js';
@Module({ controllers: [FilesController] })
export class FilesModule {}
EOF

cat > api/src/files/files.controller.ts <<'EOF'
import { Controller, Get, Param, Res } from '@nestjs/common';
import type { FastifyReply } from 'fastify';
import { createReadStream } from 'node:fs';
import { stat } from 'node:fs/promises';
import path from 'node:path';

@Controller('files')
export class FilesController {
  FILE_ROOT = process.env.FILE_ROOT || '/srv/permit-data';
  @Get('*')
  async stream(@Param() params: any, @Res() res: FastifyReply) {
    const rel = (params['*'] as string) || '';
    const safe = rel.replace(/\.\.+/g, '');
    const abs = path.join(this.FILE_ROOT, safe);
    const st = await stat(abs);
    res.header('Content-Length', String(st.size));
    res.header('Content-Type', 'application/pdf');
    return res.send(createReadStream(abs));
  }
}
EOF

########################################
# API: PDF (pdf-lib fill/flatten) + Controller
########################################
cat > api/src/pdf/pdf.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { PdfService } from './pdf.service.js';
import { PdfController } from './pdf.controller.js';
import { PrismaModule } from '../prisma/prisma.module.js';
@Module({ imports: [PrismaModule], providers: [PdfService], controllers: [PdfController], exports: [PdfService] })
export class PdfModule {}
EOF

cat > api/src/pdf/pdf.service.ts <<'EOF'
import { Injectable } from '@nestjs/common';
import { PDFDocument } from 'pdf-lib';
import { promises as fs } from 'node:fs';

@Injectable()
export class PdfService {
  async discoverFields(filePath: string) {
    const bytes = await fs.readFile(filePath);
    const pdf = await PDFDocument.load(bytes);
    const form = pdf.getForm();
    return form.getFields().map(f => ({ name: f.getName(), type: f.constructor.name }));
  }

  async fillToBuffer(filePath: string, values: Record<string,string|boolean>, flatten = true): Promise<Uint8Array> {
    const bytes = await fs.readFile(filePath);
    const pdf = await PDFDocument.load(bytes);
    const form = pdf.getForm();
    for (const [k,v] of Object.entries(values || {})) {
      // @ts-ignore
      const field = form.getFieldMaybe?.(k) ?? form.getTextField?.(k) ?? form.getField?.(k);
      if (!field) continue;
      // naive set
      // @ts-ignore
      if (typeof v === 'boolean' && field.check) v ? field.check() : field.uncheck();
      else {
        // @ts-ignore
        field.setText?.(String(v));
        // @ts-ignore
        field.select?.(String(v));
      }
    }
    if (flatten) form.flatten();
    return pdf.save();
  }
}
EOF

cat > api/src/pdf/pdf.controller.ts <<'EOF'
import { Body, Controller, Post } from '@nestjs/common';
import { PdfService } from './pdf.service.js';
import path from 'node:path';
import { promises as fs } from 'node:fs';
import crypto from 'node:crypto';

class RenderDto {
  templatePath!: string; // abs or FILE_ROOT-relative
  values!: Record<string, string | boolean>;
  flatten?: boolean;
}

@Controller('pdf')
export class PdfController {
  FILE_ROOT = process.env.FILE_ROOT || '/srv/permit-data';
  constructor(private readonly pdf: PdfService) {}

  @Post('render')
  async render(@Body() dto: RenderDto) {
    const abs = dto.templatePath.startsWith('/') ? dto.templatePath : path.join(this.FILE_ROOT, dto.templatePath);
    const buf = await this.pdf.fillToBuffer(abs, dto.values || {}, dto.flatten ?? true);
    const outDir = path.join(this.FILE_ROOT, 'filled');
    await fs.mkdir(outDir, { recursive: true });
    const outPath = path.join(outDir, `${crypto.randomUUID()}.pdf`);
    await fs.writeFile(outPath, Buffer.from(buf));
    const rel = `filled/${path.basename(outPath)}`;
    return { filePath: rel, url: `/api/files/${rel}` };
  }
}
EOF

########################################
# API: Templates (register from finalized upload + discover fields + save maps)
########################################
cat > api/src/templates/templates.module.ts <<'EOF'
import { Module } from '@nestjs/common';
import { TemplatesController } from './templates.controller.js';
import { PrismaModule } from '../prisma/prisma.module.js';
import { PdfModule } from '../pdf/pdf.module.js';
@Module({ imports: [PrismaModule, PdfModule], controllers: [TemplatesController] })
export class TemplatesModule {}
EOF

cat > api/src/templates/templates.controller.ts <<'EOF'
import { Body, Controller, Get, Param, Post, Put } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service.js';
import { PdfService } from '../pdf/pdf.service.js';

@Controller('templates')
export class TemplatesController {
  constructor(private prisma: PrismaService, private pdf: PdfService) {}

  @Post()
  async create(@Body() body: { jptId?: string, name: string, storageUri: string, sha256?: string }) {
    const filePath = body.storageUri.replace(/^file:\/\//, '');
    const fields = await this.pdf.discoverFields(filePath);
    const tpl = await this.prisma.pdfTemplate.create({
      data: {
        name: body.name,
        storageUri: body.storageUri,
        sha256: body.sha256 ?? '',
        jptId: body.jptId ?? (await this.ensureDefaultJpt()),
        acroFieldsJson: fields
      }
    });
    return { id: tpl.id, name: tpl.name, fields };
  }

  private async ensureDefaultJpt(): Promise<string> {
    const jpt = await this.prisma.jurisdictionPermitType.findFirst();
    if (!jpt) throw new Error('No Jurisdiction/PermitType seeded');
    return jpt.id;
  }

  @Get(':id/fields')
  async fields(@Param('id') id: string) {
    const t = await this.prisma.pdfTemplate.findUniqueOrThrow({ where: { id } });
    return { fields: t.acroFieldsJson as any[] };
  }

  @Put(':id/field-maps')
  async saveMaps(@Param('id') id: string, @Body() body: { maps: { fieldName: string, sourcePath: string, transformFn?: string }[] }) {
    await this.prisma.pdfFieldMap.deleteMany({ where: { pdfTemplateId: id } });
    await this.prisma.pdfFieldMap.createMany({ data: body.maps.map(m => ({ ...m, pdfTemplateId: id })) });
    return { ok: true, count: body.maps.length };
  }
}
EOF

########################################
# WEB: package.json, Vite, Dockerfile, basic pages + Uppy demo
########################################
cat > web/package.json <<'EOF'
{
  "name": "permit-web",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview --port 5173"
  },
  "dependencies": {
    "@mantine/core": "^7.13.2",
    "@mantine/dates": "^7.13.2",
    "@mantine/hooks": "^7.13.2",
    "@tanstack/react-query": "^5.52.0",
    "axios": "^1.7.7",
    "pdfjs-dist": "^4.8.69",
    "react": "^18.3.1",
    "react-dom": "^18.3.1",
    "react-router-dom": "^6.26.2",
    "@uppy/core": "^4.2.0",
    "@uppy/react": "^4.1.2",
    "@uppy/tus": "^4.1.1",
    "yjs": "^13.6.18",
    "y-websocket": "^2.0.3",
    "zod": "^3.23.8",
    "dayjs": "^1.11.13"
  },
  "devDependencies": {
    "@types/node": "^22.5.4",
    "@types/react": "^18.3.8",
    "@types/react-dom": "^18.3.0",
    "typescript": "^5.5.4",
    "vite": "^5.4.3"
  }
}
EOF

cat > web/vite.config.ts <<'EOF'
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
export default defineConfig({
  plugins: [react()],
  server: { port: 5173, proxy: { '/api': 'http://localhost:3000' } },
  build: { outDir: 'dist' }
});
EOF

cat > web/Dockerfile <<'EOF'
FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json* ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginx:alpine
COPY --from=build /app/dist /usr/share/nginx/html
RUN printf 'server { listen 80; root /usr/share/nginx/html; location / { try_files $uri /index.html; } }' > /etc/nginx/conf.d/default.conf
EOF

cat > web/index.html <<'EOF'
<!doctype html><html lang="en"><head><meta charset="UTF-8"/><meta name="viewport" content="width=device-width, initial-scale=1.0"/><title>Permit Manager</title></head><body><div id="root"></div><script type="module" src="/src/main.tsx"></script></body></html>
EOF

cat > web/src/app/queryClient.ts <<'EOF'
import { QueryClient } from "@tanstack/react-query";
export const queryClient = new QueryClient({ defaultOptions: { queries: { refetchOnWindowFocus: false, staleTime: 30000 } }});
EOF

cat > web/src/app/http.ts <<'EOF'
import axios from "axios";
export const api = axios.create({ baseURL: import.meta.env.VITE_API_URL || "/api" });
api.interceptors.request.use((config) => {
  const token = localStorage.getItem("access_token");
  if (token) config.headers.Authorization = `Bearer ${token}`;
  return config;
});
EOF

cat > web/src/app/routes.tsx <<'EOF'
import { createBrowserRouter, Navigate } from "react-router-dom";
import Login from "../features/auth/Login";
import Dashboard from "../features/dashboard/Dashboard";
import PackageList from "../features/packages/list/PackageList";
function AuthGateWrapper({ children }: { children: JSX.Element }) {
  const token = localStorage.getItem("access_token");
  return token ? children : <Navigate to="/login" replace />;
}
export const router = createBrowserRouter([
  { path: "/login", element: <Login /> },
  { path: "/", element: <AuthGateWrapper><Dashboard /></AuthGateWrapper> },
  { path: "/packages", element: <AuthGateWrapper><PackageList /></AuthGateWrapper> },
  { path: "*", element: <Navigate to="/" /> }
]);
EOF

cat > web/src/main.tsx <<'EOF'
import React from "react";
import ReactDOM from "react-dom/client";
import { MantineProvider } from "@mantine/core";
import { RouterProvider } from "react-router-dom";
import { QueryClientProvider } from "@tanstack/react-query";
import { queryClient } from "./app/queryClient";
import { router } from "./app/routes";
ReactDOM.createRoot(document.getElementById("root")!).render(
  <QueryClientProvider client={queryClient}>
    <MantineProvider defaultColorScheme="auto">
      <RouterProvider router={router} />
    </MantineProvider>
  </QueryClientProvider>
);
EOF

cat > web/src/features/auth/Login.tsx <<'EOF'
import { useState } from "react";
import { api } from "../../app/http";
export default function Login() {
  const [email, setEmail] = useState("admin@local");
  const [password, setPassword] = useState("admin123");
  const [err, setErr] = useState<string | null>(null);
  async function submit(e: React.FormEvent) {
    e.preventDefault(); setErr(null);
    try {
      const res = await api.post("/api/auth/login", { email, password });
      localStorage.setItem("access_token", res.data.accessToken);
      location.href = "/";
    } catch (e:any) { setErr(e?.response?.data?.message || "Login failed"); }
  }
  return (
    <form onSubmit={submit} style={{ maxWidth: 360, margin: "10vh auto" }}>
      <h2>Sign in</h2>
      <label>Email</label><input value={email} onChange={(e)=>setEmail(e.target.value)} style={{ width: "100%" }}/>
      <label>Password</label><input type="password" value={password} onChange={(e)=>setPassword(e.target.value)} style={{ width: "100%" }}/>
      {err && <p style={{ color: "crimson" }}>{err}</p>}
      <button type="submit" style={{ marginTop: 12 }}>Login</button>
    </form>
  );
}
EOF

cat > web/src/features/dashboard/Dashboard.tsx <<'EOF'
import UploadTemplateDemo from "../attachments/UploadTemplateDemo";
export default function Dashboard() {
  return (
    <main style={{ padding: 24 }}>
      <h1>Permit Manager</h1>
      <p>Upload a PDF template below to register & discover fields.</p>
      <UploadTemplateDemo />
    </main>
  );
}
EOF

cat > web/src/features/packages/list/PackageList.tsx <<'EOF'
export default function PackageList() {
  return (
    <main style={{ padding: 24 }}>
      <h2>Packages</h2>
      <p>Coming soon.</p>
    </main>
  );
}
EOF

cat > web/src/features/attachments/UploadTemplateDemo.tsx <<'EOF'
import Uppy from "@uppy/core";
import { Dashboard } from "@uppy/react";
import Tus from "@uppy/tus";
import { useMemo, useState } from "react";
import { api } from "../../app/http";

export default function UploadTemplateDemo() {
  const [result, setResult] = useState<any | null>(null);
  const uppy = useMemo(() => new Uppy({
    restrictions: { maxFileSize: 150 * 1024 * 1024, allowedFileTypes: [".pdf"] },
    autoProceed: true,
  }).use(Tus, { endpoint: "/api/uploads/tus" }), []);

  async function onComplete() {
    const [f] = uppy.getFiles();
    const fileId = new URL(f.uploadURL!).pathname.split('/').pop()!;
    const finalize = await api.post("/api/uploads/finalize", { fileId, filename: f.name });
    const tpl = await api.post("/api/templates", {
      name: f.name,
      storageUri: finalize.data.storageUri,
      sha256: finalize.data.sha256
    });
    setResult({ finalize: finalize.data, template: tpl.data });
  }

  uppy.off("complete").on("complete", onComplete);

  return (
    <div>
      <Dashboard uppy={uppy as any} proudlyDisplayPoweredByUppy={false} hideUploadButton />
      {result && (
        <pre style={{ background: "#111", color: "#0f0", padding: 12, overflow: "auto" }}>
{JSON.stringify(result, null, 2)}
        </pre>
      )}
    </div>
  );
}
EOF

########################################
# README
########################################
cat > README.md <<'EOF'
# Building Permit Package Manager — Scaffold v3

Includes:
- **API** (NestJS 11, Prisma 6, Postgres 16, Argon2, pdf-lib)
- **Uploads**: tus receiver + finalize (ClamAV scan, 150 MB limit)
- **Templates**: register from uploaded PDF, discover AcroForm fields
- **PDF**: fill & flatten endpoint, file streaming under /api/files/*
- **Web** (React+Vite) with demo upload & field discovery
- **Deploy** (Docker Compose + Caddy), y-websocket service (ready for later collab)

## Quickstart (Docker Compose)
```bash
cp api/.env.example api/.env
docker compose -f deploy/docker-compose.yml build
docker compose -f deploy/docker-compose.yml up -d

# DB migrate + seed
docker compose -f deploy/docker-compose.yml exec api npx prisma migrate deploy
docker compose -f deploy/docker-compose.yml exec api node prisma/seed.js
EOF