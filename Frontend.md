# Frontend (React 19 + MUI) – Notes

## Stack
React 19, React Router 7, TanStack Query v5, MUI + X DataGrid, react-pdf.

## Env
- VITE_API_BASE_URL=/api (Caddy/NGINX proxy to API)
- Cookie-based auth from /auth/login

## Structure
- src/lib: api client (zod-validated), queryClient, theme, types
- src/components: AppShell, PdfPreview, SignaturePad
- src/routes: Login, Dashboard, Packages, PackageDetail, AdminChecklists, PdfMapper

## Performance
- Query staleTime 60s; DataGrid virtualization; PDF preview lazy tab (optional).

## Testing
- Vitest + RTL; add MSW to mock /api for interaction tests.

## Roadmap
- Upload UI for PDF templates & mapping
- Attachments uploader with progress
- Role-based route guards for /admin/*
- Calendar dashboard

# run from repo root
chmod +x update_frontend.sh
./update_frontend.sh
# optional:
#   QUIET=1 ./update_frontend.sh
#   NO_INSTALL=1 ./update_frontend.sh   # skip npm ci (CI will run it)

cd apps/web
npm run dev         # dev server at http://localhost:5173
# with your API on :8080, try:
#  - /login (admin@local / admin123!)
#  - /packages (list)
#  - /packages/:id (detail)