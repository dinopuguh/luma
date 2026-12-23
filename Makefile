.PHONY: build app run install clean icon

build:
	swift build

app:
	scripts/build-app.sh $(VERSION)

run: app
	open dist/Luma.app

install: app
	rm -rf /Applications/Luma.app && cp -R dist/Luma.app /Applications/

icon:
	swift scripts/make-icon.swift

clean:
	rm -rf .build dist
