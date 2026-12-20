# .copr/Makefile
#
# Invoked by Copr as: make -f .copr/Makefile srpm outdir="<outdir>" spec="<spec_path>"
# CWD is Copr's checkout of this repo. Network access is available only in
# this step, so the official .deb is downloaded and verified here (update.sh:
# pinned key -> InRelease -> Packages.gz -> .deb) and goes into the SRPM;
# the binary build in mock needs no network and re-checks the pinned sha256.
# The make_srpm chroot is minimal, so tools are installed on demand.

NAME := signal-desktop
spec ?= $(NAME).spec
outdir ?= $(CURDIR)

.PHONY: srpm
srpm:
	set -e; \
	for t in curl gpgv zcat rpmbuild; do command -v $$t >/dev/null 2>&1 || missing=1; done; \
	[ -z "$$missing" ] || dnf install -y curl gnupg2 gzip rpm-build; \
	workdir=$$(mktemp -d); \
	SPEC="$(abspath $(spec))" ./update.sh fetch --sourcedir "$$workdir/SOURCES"; \
	cp -p "$(dir $(abspath $(spec)))"*.metainfo.xml "$$workdir/SOURCES/"; \
	rpmbuild -bs \
		--define "_topdir $$workdir" \
		--define "_sourcedir $$workdir/SOURCES" \
		--define "_srcrpmdir $(outdir)" \
		"$(spec)"; \
	rm -rf "$$workdir"
