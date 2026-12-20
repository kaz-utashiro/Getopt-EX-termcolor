=head1 NAME

Getopt::EX::termcolor::XTerm

=head1 SYNOPSIS

use Getopt::EX::termcolor::XTerm;

=head1 DESCRIPTION

This is a L<Getopt::EX::termcolor> module for XTerm.

=head1 SEE ALSO

L<Getopt::EX::termcolor>

L<https://www.xfree86.org/current/ctlseqs.html>

=cut

package Getopt::EX::termcolor::XTerm;

use v5.14;
use warnings;

use Exporter 'import';
our @EXPORT_OK = qw(test);

use Carp;
use Data::Dumper;
use IO::Handle;
use Term::ReadKey;
use POSIX qw(tcgetpgrp);
use IO::Select;

use Getopt::EX::termcolor;

sub get_colors {
    map {
	my @rgb = get_color($_);
	@rgb ? undef : [ @rgb ];
    } @_;
}

my %alias = qw(
    foreground text_foreground
    background text_background
    );

sub get_color {
    my $res = lc shift;
    $res = $alias{$res} if $alias{$res};
    return ask_color_rgb($res);
}

our $debug = $ENV{DEBUG_GETOPTEX};
# The request is followed by Primary Device Attributes (DA1), which
# virtually every terminal answers, and the reply is read until the
# DA1 answer arrives.  The timeout only matters for a terminal that
# answers neither, so it can be generous.
our $TIMEOUT = $ENV{TERMCOLOR_XTERM_TIMEOUT} || 0.5;

use constant {
    CSI => "\e[", # Control Sequence Introducer
    OSC => "\e]", # Operating System Command
};

sub osc_command {
    OSC . join(';', @_) . "\a";
}

use List::Util qw(pairmap);

my @oscPs_map = qw(
    10 text_foreground
    11 text_background
    12 text_cursor
    13 mouse_foreground
    14 mouse_background
    15 Tektronix_foreground
    16 Tektronix_background
    17 highlight_background
    18 Tektronix_cursor
    19 highlight_foreground
    );
my %oscPs = pairmap { $b => $a, lc $b => $a } @oscPs_map;
my @oscPs_names = pairmap { $b } @oscPs_map;

sub uncntrl {
    $_[0] =~ s/([^\040-\176])/sprintf "\\%03o", ord $1/gear;
}

# OSC Set Text Parameter
sub osc_stp {
    my $Ps = shift;
    if ($Ps !~ /^\d+$/) {
	$Ps = $oscPs{$Ps} or die "$Ps: invalid";
    }
    osc_command $Ps, @_;
}

my $osc_st_re = qr/[\a\x9c]|\e\\/;
my $da1_request = CSI . "c";
my $da1_answer_re = qr/\e\[\?[\d;]*c\z/;
my $osc_answer_re = qr/\e\]\d+;(?<answer>[\x08-\x13\x20-\x7d]*)$osc_st_re/;

sub osc_answer {
    @_ or return;
    defined $_[0] or return;
    $_[0] =~ $osc_answer_re and $+{answer};
}

sub ask {
    my $request = shift;
    if ($debug) {
	printf STDERR "[%s] Request: %s\n",
	    __PACKAGE__,
	    uncntrl $request;
    }
    open my $tty, "+<", "/dev/tty" or return;
    # A process outside the foreground process group must not touch
    # the terminal: tcsetattr(3) and read(2) would stop it with
    # SIGTTOU/SIGTTIN, as happens inside a process substitution.
    # Ignore the signals as well, so that a race with the shell
    # handing over the terminal ends in a failed read, not a stop.
    if (tcgetpgrp(fileno $tty) != getpgrp()) {
	warn sprintf("[%s] Not in foreground: skip\n", __PACKAGE__) if $debug;
	return;
    }
    local $SIG{TTOU} = local $SIG{TTIN} = q(IGNORE);
    ReadMode "cbreak", $tty;
    # Input already waiting on the terminal (type-ahead, or a command
    # sent by a terminal multiplexer restoring a session) would be read
    # as part of the answer and lost.  Leave it to the shell and skip.
    if (IO::Select->new($tty)->can_read(0)) {
	ReadMode "restore", $tty;
	warn sprintf("[%s] Pending input: skip\n", __PACKAGE__) if $debug;
	return;
    }
    # Send DA1 after the request.  Terminals answer in order, so the
    # OSC answer, if any, comes before the DA1 answer.  Reading up to
    # the DA1 answer leaves no late reply behind to leak into the
    # shell's input.
    printflush $tty $request . $da1_request;
    my $timeout = $TIMEOUT;
    my $answer = '';
    while (defined (my $key = ReadKey $timeout, $tty)) {
	if (0 and $debug) {
	    printf STDERR "[%s] ReadKey: \"%s\"\n",
		__PACKAGE__,
		$key =~ /\P{Cc}/ ? $key : uncntrl $key;
	}
	$answer .= $key;
	last if $answer =~ $da1_answer_re;
    }
    ReadMode "restore", $tty;
    if ($debug) {
	printf STDERR "[%s] Answer:  %s\n",
	    __PACKAGE__,
	    uncntrl $answer;
    }
    return $answer;
}

use List::Util qw(max);

sub set_color_rgb {
    my $rgb = osc_answer ask osc_stp @_ or return;
    my @rgb = $rgb =~ m{rgb:([\da-f]+)/([\da-f]+)/([\da-f]+)}i or return;
    my $max = (2 ** (length($1) * 4)) - 1;
    my @opt = $max == 255 ? () : ( { max => $max } );
    ( @opt, map { hex } @rgb );
}

sub ask_color_rgb {
    set_color_rgb @_, '?';
}

do { test() } if __FILE__ eq $0;

sub test {
    local $Data::Dumper::Indent = 1;
    local $Data::Dumper::Terse = 1;
    my $max = max map { length } @oscPs_names;
    for my $name (@oscPs_names) {
	my @rgb = ask_color_rgb $name;
	printf "%*s: %s",
	    $max, $name,
	    @rgb ? Dumper(\@rgb)=~s/\n(?!\z)\s*/ /gr : "n/a\n";
    }
    for my $number (0 .. 255) {
	my @rgb = ask_color_rgb(4, $number);
	printf "%*d: %s",
	    $max, $number,
	    @rgb ? Dumper(\@rgb)=~s/\n(?!\z)\s*/ /gr : "n/a\n";
    }
}

1;
