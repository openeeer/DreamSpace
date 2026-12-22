# DreamSpace Backend (Go + SQLite + Vercel AI Gateway)

## Стек
- **Go 1.24** (`CGO_ENABLED=0` — один статический бинарник для Linux VPS)
- **SQLite** (`modernc.org/sqlite`, WAL-режим, встроенные миграции)
- **Vercel AI Gateway** (`https://ai-gateway.vercel.sh/v1`) — все модели (голос, анализ, промпт обложки, генерация обложки) задаются через `.env` без пересборки.

## Локальный запуск
```bash
cd backend
cp .env.example .env
# Заполнить JWT_SECRET и AI_GATEWAY_API_KEY
go run ./cmd/server
```

## Сборка под Linux VPS (с любой ОС)
```bash
cd backend
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o dreamspace-server ./cmd/server
```

## Проверка тестов
```bash
cd backend
go test -v ./...
```
