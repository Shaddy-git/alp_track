.PHONY: setup test run migrate quality backup restore verify

ifeq ($(OS),Windows_NT)
PYTHON := .venv/Scripts/python.exe

setup:
	powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup.ps1
else
PYTHON := .venv/bin/python

setup:
	bash scripts/setup.sh
endif

test:
	$(PYTHON) -m pytest tests/ -v

run:
	$(PYTHON) manage.py

migrate:
	$(PYTHON) -m flask --app manage.py db upgrade

quality:
	$(PYTHON) -m ruff check backend tests
	$(PYTHON) -m bandit -r backend -ll

backup:
	bash scripts/backup.sh

restore:
	bash scripts/restore.sh "$(BACKUP_FILE)"

verify: quality
	$(PYTHON) -m pytest tests/ -v --cov=backend --cov-report=term-missing --cov-fail-under=40
	



# Использование системного Python внутри тестового контейнера
ifeq ($(IN_CONTAINER),1)
PYTHON := python
endif

.PHONY: container-check

container-check:
	bash scripts/container-check.sh

.PHONY: container-backup container-restore-check
container-backup:
	bash scripts/container-backup.sh

container-restore-check:
	bash scripts/container-restore-check.sh "$(BACKUP_FILE)"
