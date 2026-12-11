.PHONY: install configure doctor devices packet vara pat lint app app-install dmg release-prep icon test
install:   ; scripts/install.sh
configure: ; scripts/configure.sh
doctor:    ; scripts/doctor.sh
devices:   ; vardefm devices
packet:    ; scripts/run.sh packet
vara:      ; scripts/run.sh vara
pat:       ; scripts/run.sh pat
lint:      ; shellcheck -x -S warning scripts/*.sh
app:         ; scripts/bundle-app.sh
app-install: ; scripts/bundle-app.sh --install
dmg:         ; scripts/bundle-app.sh && scripts/make-dmg.sh
release-prep: ; scripts/prepare-release.sh $(VERSION)
icon:        ; scripts/make-icon.sh
test:        ; swift test
