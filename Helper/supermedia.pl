# Nạp libsupermedia.dylib vào perl của Apple rồi chạy hàm sn_main (xem supermedia.m).
use strict;
use warnings;
use DynaLoader;

my $lib = shift @ARGV or die "thiếu đường dẫn thư viện\n";
my $handle = DynaLoader::dl_load_file($lib, 0) or die "không nạp được thư viện: " . DynaLoader::dl_error() . "\n";
my $sym = DynaLoader::dl_find_symbol($handle, "sn_main") or die "không thấy sn_main: " . DynaLoader::dl_error() . "\n";
my $sub = DynaLoader::dl_install_xsub("main::sn_main", $sym);
&$sub();
