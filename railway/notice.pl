#!/usr/bin/perl
# Railway wrapper: a plain page on $PORT explaining why SonarQube isn't serving yet (first start,
# a bad variable, too little memory, no database), so the deploy shows a reason instead of a
# crash loop. Answers 200 on every path (the healthcheck is /api/system/status) and closes each
# connection, saying so, because Railway's edge reuses connections it believes are open.
# Usage: notice.pl FILE PORT   (FILE: first line the title, then paragraphs split by blank lines)
use strict;
use warnings;
use IO::Socket::IP;

my ($file, $port) = @ARGV;
$SIG{TERM} = sub { exit 0 };
$SIG{PIPE} = 'IGNORE';

sub esc { my $s = shift; $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; return $s }

sub page {
    my $text = "SonarQube is starting\n";
    if (open(my $fh, '<', $file)) { local $/; $text = <$fh>; close $fh }
    my ($title, @rest) = split /\n/, $text;
    my $paras = join "\n", map {
        my $p = esc($_); $p =~ s/`([^`]+)`/<code>$1<\/code>/g; "<p>$p</p>"
    } grep { /\S/ } split /\n\s*\n/, join("\n", @rest);
    $title = esc($title // 'SonarQube');
    return <<"HTML";
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="refresh" content="20">
<title>$title</title><style>
body{font:16px/1.55 system-ui,-apple-system,Segoe UI,sans-serif;max-width:44rem;margin:4rem auto;padding:0 1.25rem;color:#1f2933}
h1{font-size:1.45rem;color:#126ed3}code{background:#eef2f7;padding:.1rem .3rem;border-radius:4px;font-size:.92em}
small{color:#66788a}</style></head><body><h1>$title</h1>
$paras
<p><small>Shown by the Railway template's start script. This page reloads every 20 seconds.</small></p>
</body></html>
HTML
}

my $srv = IO::Socket::IP->new(LocalHost => '::', LocalPort => $port, Listen => 64,
                              ReuseAddr => 1, V6Only => 0)
       || IO::Socket::IP->new(LocalHost => '0.0.0.0', LocalPort => $port, Listen => 64, ReuseAddr => 1)
       || die "notice: can't listen on $port: $!\n";
while (1) {
    my $c = $srv->accept or next;
    eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 5;
        my $req = <$c> // '';
        while (defined(my $l = <$c>)) { last if $l =~ /^\r?\n$/ }
        my $body = page();
        utf8::encode($body) if utf8::is_utf8($body);
        my $head = $req =~ /^HEAD /;
        print $c "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
               . "Connection: close\r\nContent-Length: " . length($body) . "\r\n\r\n" . ($head ? '' : $body);
        alarm 0;
    };
    close $c;
}
