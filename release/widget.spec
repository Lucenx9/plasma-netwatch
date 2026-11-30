Name: plasma-netwatch
Version: %{widget_version}
Release: 1
Summary: Network monitor widget for KDE Plasma 6
License: GPL-2.0-or-later
URL: https://github.com/Lucenx9/plasma-netwatch
BuildArch: noarch
Source0: netwatch.plasmoid
Source1: LICENSE
Requires: python3
# The distributed archive contains the complete widget.
%global debug_package %{nil}

%description
Shows interface rates, application traffic and connection history in KDE Plasma 6.

%install
dest=%{buildroot}%{_datadir}/plasma/plasmoids/org.kde.plasma.netwatch
mkdir -p "$dest"
unzip -q %{SOURCE0} -d "$dest"
install -Dm644 %{SOURCE1} %{buildroot}%{_licensedir}/%{name}/LICENSE

%files
%{_datadir}/plasma/plasmoids/org.kde.plasma.netwatch/
%license %{_licensedir}/%{name}/LICENSE
