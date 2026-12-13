# Built by `make rpm` from an installed tree (%{root}); the dependencies come from the distribution.
Name:           bazuca-transfer
Version:        %{version}
Release:        1
Summary:        Two-pane FTP, FTPS and SFTP client
License:        MIT
URL:            https://github.com/BazucaSoft/bazuca-transfer
BuildArch:      noarch
Requires:       python3 >= 3.10, python3-gobject, gtk4, libadwaita >= 1.5, libsecret, python3-paramiko, librsvg2

%description
Your computer on one side, your servers on the other: drag files between them. FTP, FTP with TLS and SFTP,
passwords in the keyring, list, column and icon views, and the Pólvora design of the Bazuca Soft apps.

%install
cp -a %{root}/. %{buildroot}/

%files
/usr/bin/bazuca-transfer
/usr/lib/bazuca-transfer
/usr/share/com.bazucasoft.Transfer
/usr/share/applications/com.bazucasoft.Transfer.desktop
/usr/share/metainfo/com.bazucasoft.Transfer.metainfo.xml
/usr/share/icons/hicolor/scalable/apps/com.bazucasoft.Transfer.svg
