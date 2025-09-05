# Permit Manager – Deployment

## Prereqs
- Node.js 20+
- Docker & Docker Compose (optional, recommended)
- PostgreSQL 15+ (if running bare‑metal)
- Ubuntu or Arch Linux
- Data path: `/srv/permit-data` with subfolders `templates/`, `filled/`, `attachments/`

## Configure
Copy `.env.example` → `.env` and set:
- `DATABASE_URL` to your Postgres
- `FILE_ROOT=/srv/permit-data`
- Gmail SMTP (App Password): `SMTP_HOST=smtp.gmail.com`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM`

Create data dirs:
```bash
sudo mkdir -p /srv/permit-data/{templates,filled,attachments}
sudo chown -R $USER:$USER /srv/permit-data

Install & Build
npm ci
npm -w apps/api run prisma:gen
npx prisma migrate dev --schema apps/api/prisma/schema.prisma
npm run seed
npm run build

Docker

cd infra
docker compose up -d --build
# First time:
docker compose exec api npx prisma migrate deploy
docker compose exec api node -e "console.log('DB URL:', process.env.DATABASE_URL)"

Open: http://<server-ip>/ (Caddy proxies web & /api)

Run (Bare‑metal)
	•	API: node apps/api/dist/main.js
	•	Web (preview): npm -w apps/web run preview (serve dist via Caddy/NGINX for prod)
	•	Systemd units in infra/systemd/ (edit paths and user, then systemctl enable --now)

First Login

Seeded admin: admin@local / admin123! (change immediately).
Use /auth/login to receive cookie token.

Import Single‑Family Checklists

Use the Admin Import endpoint:


POST /api/admin/checklists/import
Content-Type: application/json


Body: JSON as provided for each county/template.

PDF Templates
	•	Upload your AcroForm PDFs into FILE_ROOT/templates/<countyId>/<permitTypeId>/... and create PDFTemplate records (via DB or future admin screen).
	•	Use POST /api/packages/:id/fill-pdf/:templateId to produce a filled copy in FILE_ROOT/filled/<packageId>/....

Email Notifications

With .env SMTP set, status changes can trigger mail (hook in PackagesService.setStatus).

Backup

Run infra/scripts/backup.sh with DATABASE_URL exported. It writes /backups/permit_*.sql and /backups/data_*.tgz.

Hardening
	•	Expose via HTTPS (configure Caddy host + TLS).
	•	Turn on secure cookies in production.
	•	Restrict file types and max sizes for uploads (add Nest Multer limits).
	•	Rotate logs; monitor /srv/permit-data disk use.