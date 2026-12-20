# Repackage of the official Signal Desktop .deb (Electron app, prebuilt).
# Get/verify the .deb and update Version/sha256 with ./update.sh
# https://github.com/ykne/signal-desktop-rpm

%global deb_sha256 83b99e062dc5259871dacd692a069c8f426822845981dab10d0540e0bc32d2a1
%global appdir /opt/Signal

# Prebuilt binaries: no debuginfo, no stripping or other brp processing
# (stripping would also damage the fused Electron binary).
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none

# Automatic Requires from the ELF files, but do not advertise the bundled
# libraries (libvulkan.so.1, libffmpeg.so, ...) to the rest of the system,
# and drop the requirement that only the bundled libffmpeg satisfies.
%global __provides_exclude_from ^%{appdir}/.*$
%global __requires_exclude ^libffmpeg\\.so.*$

Name:           signal-desktop
Version:        8.39.3
Release:        3%{?dist}
Summary:        Private messaging from your desktop
License:        AGPL-3.0-only
URL:            https://signal.org/
Source0:        https://updates.signal.org/desktop/apt/pool/s/signal-desktop/signal-desktop_%{version}_amd64.deb
Source1:        org.signal.Signal.metainfo.xml
ExclusiveArch:  x86_64

BuildRequires:  binutils
BuildRequires:  tar
BuildRequires:  xz
BuildRequires:  desktop-file-utils
BuildRequires:  appstream
BuildRequires:  libxml2

# Loaded with dlopen() or executed, so not found by the ELF dependency generator
Requires:       libnotify
Requires:       libsecret
Requires:       xdg-utils
Requires:       hicolor-icon-theme
# OS authentication prompts for backups, plaintext export, device linking
Recommends:     polkit

%description
Signal Desktop is an Electron application that links with Signal on Android
or iOS. This package repackages the official Debian package published by
Signal Messenger, LLC.

%prep
echo "%{deb_sha256}  %{SOURCE0}" | sha256sum -c
%setup -q -c -T
ar x %{SOURCE0}
tar -xf data.tar.*

%build
# nothing to build

%install
install -d %{buildroot}/opt
cp -a opt/Signal %{buildroot}%{appdir}
chmod 0755 %{buildroot}%{appdir}/chrome-sandbox

install -d %{buildroot}%{_bindir}
ln -s ../../opt/Signal/signal-desktop %{buildroot}%{_bindir}/signal-desktop

install -Dpm0644 usr/share/applications/signal-desktop.desktop \
    %{buildroot}%{_datadir}/applications/signal-desktop.desktop
# Minimize to the system tray instead of quitting when the window is closed
sed -i 's|^Exec=%{appdir}/signal-desktop %%U$|Exec=%{appdir}/signal-desktop --use-tray-icon %%U|' \
    %{buildroot}%{_datadir}/applications/signal-desktop.desktop
grep -qx 'Exec=%{appdir}/signal-desktop --use-tray-icon %%U' \
    %{buildroot}%{_datadir}/applications/signal-desktop.desktop
for d in usr/share/icons/hicolor/*/apps; do
    install -Dpm0644 $d/signal-desktop.png \
        %{buildroot}%{_datadir}/icons/hicolor/$(basename $(dirname $d))/apps/signal-desktop.png
done

# Upstream's postinst copies these at install time (and misses link-device);
# ship them as regular files, named as upstream installs them.
for p in %{buildroot}%{appdir}/resources/org.signalapp.*.policy; do
    n=$(basename $p .policy); n=${n#org.signalapp.}
    install -Dpm0644 $p \
        %{buildroot}%{_datadir}/polkit-1/actions/org.signalapp.signal-desktop.$n.policy
done

# Lets software centers list the package as an application
install -Dpm0644 %{SOURCE1} %{buildroot}%{_metainfodir}/org.signal.Signal.metainfo.xml
# Ship the AppStream catalog entry too: it adds the <pkgname> that ties the
# application to this RPM. Normally the repo provides it, but Copr cannot for
# projects on Pulp storage; drop this once it does:
# https://github.com/fedora-copr/copr/issues/3499
install -d %{buildroot}%{_datadir}/swcatalog/xml
{
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<components version="1.0" origin="%{name}-copr">'
    sed -e '/^<?xml /d' -e 's|^  <id>.*</id>$|&\n  <pkgname>%{name}</pkgname>|' %{SOURCE1}
    echo '</components>'
} > %{buildroot}%{_datadir}/swcatalog/xml/%{name}-copr.xml
chmod 0644 %{buildroot}%{_datadir}/swcatalog/xml/%{name}-copr.xml

%check
desktop-file-validate %{buildroot}%{_datadir}/applications/signal-desktop.desktop
appstreamcli validate --no-net %{buildroot}%{_metainfodir}/org.signal.Signal.metainfo.xml
xmllint --noout %{buildroot}%{_datadir}/swcatalog/xml/%{name}-copr.xml
grep -qx '  <pkgname>%{name}</pkgname>' %{buildroot}%{_datadir}/swcatalog/xml/%{name}-copr.xml
# The Electron fuses must survive packaging (no stripping/rewriting)
cmp opt/Signal/signal-desktop %{buildroot}%{appdir}/signal-desktop

%posttrans
touch %{appdir}/.signal-postinst || :

%files
%dir %{appdir}
%{appdir}/*
# Touched in %%posttrans; the running app watches it to offer a restart
%ghost %attr(0644,root,root) %{appdir}/.signal-postinst
%{_bindir}/signal-desktop
%{_datadir}/applications/signal-desktop.desktop
%{_datadir}/icons/hicolor/*/apps/signal-desktop.png
%{_datadir}/polkit-1/actions/org.signalapp.signal-desktop.*.policy
%{_metainfodir}/org.signal.Signal.metainfo.xml
%{_datadir}/swcatalog/xml/%{name}-copr.xml

%changelog
* Sun Dec 20 2026 ykne <6250736+ykne@users.noreply.github.com> - 8.39.3-3
- Ship an AppStream catalog entry linking the application to the package

* Sat Dec 19 2026 ykne <6250736+ykne@users.noreply.github.com> - 8.39.3-2
- Add AppStream metainfo so software centers list Signal as an application

* Sat Dec 19 2026 ykne <6250736+ykne@users.noreply.github.com> - 8.39.3-1
- Update to 8.39.3

* Fri Dec 18 2026 ykne <6250736+ykne@users.noreply.github.com> - 8.39.2-1
- Update to 8.39.2

* Thu Dec 17 2026 ykne <6250736+ykne@users.noreply.github.com> - 8.39.1-1
- Update to 8.39.1

* Sat Dec 12 2026 ykne <6250736+ykne@users.noreply.github.com> - 8.38.0-1
- Initial package: repackaged official Signal Desktop .deb
