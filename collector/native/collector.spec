Name:           netwatch-collector
Version:        %{collector_version}
Release:        1%{?dist}
Summary:        Per-user IP traffic accounting for Plasma NetWatch
License:        GPL-2.0-or-later
URL:            https://github.com/Lucenx9/plasma-netwatch
Source0:        payload.tar.gz
Requires:       systemd, polkit
ExclusiveArch:  x86_64 aarch64
%global debug_package %{nil}

%description
Optional socket-activated service for measuring TCP, UDP and QUIC traffic.

%install
mkdir -p %{buildroot}
tar -xzf %{SOURCE0} -C %{buildroot}

%post
%systemd_post netwatch-collector@.socket
if [ "$1" -gt 1 ]; then /usr/lib/netwatch-collector/restart-active; fi

%preun
if [ "$1" -eq 0 ]; then
    /usr/lib/netwatch-collector/pre-remove || exit 1
fi

%postun
%systemd_postun netwatch-collector@.socket

%files
/usr/lib/netwatch-collector/
/usr/lib/systemd/system/netwatch-collector@.socket
/usr/lib/systemd/system/netwatch-collector@.service
/usr/share/polkit-1/actions/org.kde.plasma.netwatch.collector.policy
%license /usr/share/licenses/netwatch-collector/LICENSE
