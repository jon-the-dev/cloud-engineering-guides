.PHONY: serve build lint validate-labs check

serve:
	pipenv run mkdocs serve

build:
	pipenv run mkdocs build --strict

lint:
	markdownlint docs labs README.md

validate-labs:
	./scripts/validate-labs.sh

check: build lint validate-labs
