#!/usr/bin/env perl
# stand-in-bd.pl --- A stand-in bd (Beads) for Agent workspace's tests
#
# What the agent workspace asks of bd, answered at once, from a JSON file:
# the loops' tests of a loop's logic (which issue it takes, its naps, its
# branch, an issue handed back) run on it, as the stand-in agent
# (stand-in.el) stands in for a coding agent; a few stay on the real bd, end
# to end. The test helper puts it on the PATH as bd
# (`agent-workspace-test-with-stand-in-bd').
#
# Its issues are in .beads/stand-in.json, in BEADS_DIR, else in the first
# .beads folder up from where it runs (a project's, from its agents'
# worktrees in it too); each command holds .beads/stand-in.lock, so two
# claims at once never take the same issue. The commands, as bd has them:
#
#   create --title T [--labels L,..] [--priority N] [--type T] [--description D]
#   show ID... [--include-comments]
#   list [--status S] [--assignee A] [--closed-after YYYY-MM-DD] [--all] [--brief]
#   ready [--assignee A] [--label-any L,..] [--exclude-type T] [--claim]
#   update ID [--claim] [--status S] [--assignee A] [--add-label L]
#             [--remove-label L] [--append-notes N] [--if-assignee=A] [--if-status=S]
#   close ID [--reason R] [--force]
#   config get issue_prefix
#   history ID --events
#   dep list ID... [--direction up] [--type T]
#   count --parent P [--by-status]
#   comment ID [--] TEXT
#
# An issue's links, in its JSON: parent (an id), links ([{"type", "id"}]:
# it depends on that issue so), events (bd history's, newest last: those a
# test gives, then those its commands add), comments; show prints them as
# bd does (dependencies, each the issue linked and its dependency_type;
# comments with --include-comments), the others never.
#
# With --json, JSON as bd prints it (create: the issue; config: its key and
# value, the prefix demo, its ids'; the others: a list),
# else a line saying what it did. Options as --name VALUE or --name=VALUE;
# --limit taken, no limit kept. Its actor: BEADS_ACTOR, else USER. The time:
# STAND_IN_BD_NOW (as bd writes it: 2026-12-24T09:00:00Z), else now. Exit
# status: 0 done, 1 refused (bd's "Error updating ID: ..."), 13 an --if-
# condition not met, 2 a command or option it doesn't have (a test needing
# more of bd than it stands in for).

use strict;
use warnings;
use Cwd qw(getcwd);
use Fcntl qw(:flock);
use File::Spec;
use JSON::PP;
use POSIX qw(strftime);

my $json = JSON::PP->new->canonical;

sub fail { my ($status, $text) = @_; print STDERR "$text\n"; exit $status; }

# ====== ITS ISSUES ======

sub beads_dir {
  return $ENV{BEADS_DIR} if $ENV{BEADS_DIR} && -d $ENV{BEADS_DIR};
  my $dir = getcwd();
  while (1) {
    return "$dir/.beads" if -d "$dir/.beads";
    my $up = File::Spec->catdir($dir, File::Spec->updir);
    $up = Cwd::abs_path($up);
    fail(1, "Error: no beads database found") if !defined $up || $up eq $dir;
    $dir = $up;
  }
}

my $beads = beads_dir();
open(my $lock, '>>', "$beads/stand-in.lock") or fail(1, "Error: $beads/stand-in.lock: $!");
flock($lock, LOCK_EX) or fail(1, "Error: lock: $!");

my $file = "$beads/stand-in.json";
my $db = { next => 1, issues => [] };
if (-s $file) {
  open(my $in, '<', $file) or fail(1, "Error: $file: $!");
  local $/;
  $db = $json->decode(<$in>);
  close $in;
}

sub save {
  open(my $out, '>', "$file.new") or fail(1, "Error: $file: $!");
  print $out $json->encode($db);
  close $out;
  rename("$file.new", $file) or fail(1, "Error: $file: $!");
  # bd touches it as it writes (the app's watch).
  if (open(my $touched, '>', "$beads/last-touched")) { close $touched; }
}

sub now { $ENV{STAND_IN_BD_NOW} || strftime('%Y-%m-%dT%H:%M:%SZ', gmtime) }

# An event in an issue's history, as bd records it.
sub event {
  my ($issue, $type, %fields) = @_;
  my $n = 1 + @{$issue->{events} || []};
  push @{$issue->{events}}, {
    id => "$issue->{id}-ev$n", issue_id => $issue->{id}, event_type => $type, actor => actor(),
    old_value => '', new_value => '', created_at => now(), %fields,
  };
}

# As bd's: BEADS_ACTOR, else git's user.name, else USER.
sub actor {
  return $ENV{BEADS_ACTOR} if $ENV{BEADS_ACTOR};
  my $name = `git config user.name 2>/dev/null`;
  chomp $name;
  return length $name ? $name : ($ENV{USER} || 'stand-in');
}

sub find_issue {
  my ($id) = @_;
  my ($issue) = grep { $_->{id} eq $id } @{$db->{issues}};
  return $issue;
}

# As bd orders them: P0 first, then the oldest (ready) or the newest (list).
sub ordered { sort { $a->{priority} <=> $b->{priority} || $a->{seq} <=> $b->{seq} } @_ }
sub newest_first { sort { $a->{priority} <=> $b->{priority} || $b->{seq} <=> $a->{seq} } @_ }

# An issue as bd prints it: its fields set, nothing of the stand-in's own.
my %own = map { $_ => 1 } qw(seq links events comments);
sub shown {
  my ($issue) = @_;
  my %copy = map { $_ => $issue->{$_} } grep { !$own{$_} && defined $issue->{$_} } keys %$issue;
  delete $copy{description} unless length($issue->{description} // "");
  delete $copy{labels} unless @{$issue->{labels} || []};
  delete $copy{assignee} unless defined $issue->{assignee} && length $issue->{assignee};
  return \%copy;
}

# ====== ITS COMMAND LINE ======

my ($command, @args) = @ARGV;
fail(2, "stand-in bd: a command: create, show, list, ready, update, close, config, history, dep, count, comment")
  unless defined $command;

# Its options: (NAME => [VALUE...]) and the other words. A flag (no value):
# those named in FLAGS.
my %flags = map { $_ => 1 } qw(json claim force all include-comments events by-status brief);
my (%opt, @words);
while (@args) {
  my $arg = shift @args;
  if ($arg =~ /\A--([a-z-]+)=(.*)\z/s) {
    push @{$opt{$1}}, $2;
  } elsif ($arg =~ /\A--([a-z-]+)\z/) {
    my $name = $1;
    if ($flags{$name}) { $opt{$name} = [1]; }
    else {
      fail(2, "stand-in bd: --$name needs a value") unless @args;
      push @{$opt{$name}}, shift @args;
    }
  } elsif ($arg eq '--') {
    push @words, @args;
    @args = ();
  } elsif ($arg =~ /\A-/) {
    fail(2, "stand-in bd: no option $arg");
  } else {
    push @words, $arg;
  }
}

sub opt { my ($name) = @_; my $values = $opt{$name}; return $values ? $values->[-1] : undef; }

my %known = (
  create => [qw(json title labels priority type description)],
  show   => [qw(json include-comments)],
  list   => [qw(json status assignee closed-after all limit brief)],
  ready  => [qw(json assignee label-any exclude-type claim limit)],
  update => [qw(json claim status assignee add-label remove-label append-notes if-assignee if-status)],
  close  => [qw(json reason force)],
  config => [qw(json)],
  history => [qw(json events limit)],
  dep    => [qw(json direction type)],
  count  => [qw(json parent by-status)],
  comment => [qw(json)],
);
fail(2, "stand-in bd: no command $command") unless $known{$command};
for my $name (keys %opt) {
  fail(2, "stand-in bd: $command has no option --$name") unless grep { $_ eq $name } @{$known{$command}};
}

sub answer {
  my ($value, $text) = @_;
  if (opt('json')) { print $json->encode($value), "\n"; }
  elsif (defined $text) { print "$text\n"; }
  exit 0;
}

# ====== THE COMMANDS ======

if ($command eq 'create') {
  my $title = opt('title') // shift @words;
  fail(1, "Error: a title is required") unless defined $title && length $title;
  my $n = $db->{next}++;
  my $issue = {
    id => "demo-$n", seq => $n, title => $title, status => 'open',
    priority => 0 + (opt('priority') // 2), issue_type => opt('type') // 'task',
    labels => [map { split /,/ } @{$opt{labels} || []}],
    description => opt('description') // '', created_at => now(), updated_at => now(),
    created_by => actor(),
  };
  push @{$db->{issues}}, $issue;
  event($issue, 'created');
  event($issue, 'label_added', comment => "Added label: $_") for @{$issue->{labels}};
  save();
  answer(shown($issue), "✓ Created issue: $issue->{id}");
}

# An issue linked to another, as bd show and dep list print it.
sub linked {
  my ($issue, $type) = @_;
  return { %{shown($issue)}, dependency_type => $type };
}

if ($command eq 'show') {
  fail(1, "Error: an issue id is required") unless @words;
  my @issues = map { find_issue($_) || fail(1, "Issue $_ not found") } @words;
  my @answers = map {
    my $issue = $_;
    my $copy = shown($issue);
    my @deps;
    if (defined $issue->{parent} && (my $parent = find_issue($issue->{parent}))) {
      push @deps, linked($parent, 'parent-child');
    }
    for my $link (@{$issue->{links} || []}) {
      my $other = find_issue($link->{id}) or next;
      push @deps, linked($other, $link->{type});
    }
    $copy->{dependencies} = \@deps if @deps;
    if (opt('include-comments') && @{$issue->{comments} || []}) { $copy->{comments} = $issue->{comments}; }
    $copy;
  } @issues;
  answer(\@answers, join("\n", map { "$_->{id}: $_->{title} [$_->{status}]" } @issues));
}

if ($command eq 'history') {
  my $issue = find_issue($words[0] // '') or fail(1, "Error: issue not found");
  my @events = @{$issue->{events} || []};
  @events = ({ id => "$issue->{id}-ev0", issue_id => $issue->{id}, event_type => 'created',
               actor => $issue->{created_by} // actor(), old_value => '', new_value => '',
               created_at => $issue->{created_at} // now() }) unless @events;
  answer([reverse @events], join("\n", map { "$_->{created_at} $_->{event_type}" } @events));
}

if ($command eq 'dep') {
  fail(2, "stand-in bd: dep list only") unless ($words[0] // '') eq 'list';
  my %ids = map { $_ => 1 } @words[1 .. $#words];
  fail(1, "Error: an issue id is required") unless %ids;
  fail(2, "stand-in bd: dep list --direction up only") unless (opt('direction') // '') eq 'up';
  my @dependents;
  for my $issue (@{$db->{issues}}) {
    push @dependents, linked($issue, 'parent-child') if $ids{$issue->{parent} // ''};
    for my $link (@{$issue->{links} || []}) {
      push @dependents, linked($issue, $link->{type}) if $ids{$link->{id}};
    }
  }
  @dependents = grep { $_->{dependency_type} eq opt('type') } @dependents if defined opt('type');
  answer(\@dependents, join("\n", map { "$_->{id}: $_->{title}" } @dependents));
}

if ($command eq 'count') {
  my @issues = grep { ($_->{parent} // '') eq (opt('parent') // '') } @{$db->{issues}};
  if (opt('by-status')) {
    my %by;
    $by{$_->{status}}++ for @issues;
    answer({ groups => [map { { group => $_, count => $by{$_} } } sort keys %by], total => scalar @issues,
             schema_version => 1 }, scalar @issues);
  }
  answer({ count => scalar @issues, schema_version => 1 }, scalar @issues);
}

if ($command eq 'comment') {
  my ($id, @text) = @words;
  my $issue = find_issue($id // '') or fail(1, "Error: issue not found");
  fail(1, "Error: a comment's text is required") unless @text;
  my $n = 1 + @{$issue->{comments} || []};
  my $comment = { id => "$id-c$n", issue_id => $id, author => actor(), text => join(' ', @text), created_at => now() };
  push @{$issue->{comments}}, $comment;
  save();
  answer($comment, "Comment added to $id");
}

if ($command eq 'list') {
  my @issues = @{$db->{issues}};
  if (defined opt('status')) { @issues = grep { $_->{status} eq opt('status') } @issues; }
  elsif (!opt('all')) { @issues = grep { $_->{status} ne 'closed' } @issues; }
  if (defined opt('assignee')) { @issues = grep { ($_->{assignee} // '') eq opt('assignee') } @issues; }
  if (defined opt('closed-after')) {
    @issues = grep { defined $_->{closed_at} && substr($_->{closed_at}, 0, 10) ge opt('closed-after') } @issues;
  }
  @issues = newest_first(@issues);
  answer([map { shown($_) } @issues], join("\n", map { "$_->{id}: $_->{title}" } @issues));
}

if ($command eq 'ready') {
  my @issues = grep { $_->{status} eq 'open' } @{$db->{issues}};
  if (defined opt('assignee')) { @issues = grep { ($_->{assignee} // '') eq opt('assignee') } @issues; }
  if (defined opt('label-any')) {
    my %any = map { $_ => 1 } split /,/, opt('label-any');
    @issues = grep { grep { $any{$_} } @{$_->{labels}} } @issues;
  }
  if (defined opt('exclude-type')) {
    my %out = map { $_ => 1 } split /,/, opt('exclude-type');
    @issues = grep { !$out{$_->{issue_type}} } @issues;
  }
  @issues = ordered(@issues);
  if (opt('claim')) {
    # The first nobody has: in progress, the actor's.
    my ($issue) = grep { !defined $_->{assignee} || !length $_->{assignee} } @issues;
    my @claimed;
    if ($issue) {
      @$issue{qw(status assignee updated_at)} = ('in_progress', actor(), now());
      save();
      @claimed = (shown($issue));
    }
    answer(\@claimed, $issue ? "✓ Claimed $issue->{id}" : "No ready issue to claim");
  }
  answer([map { shown($_) } @issues], join("\n", map { "$_->{id}: $_->{title}" } @issues));
}

if ($command eq 'config') {
  fail(2, "stand-in bd: config get issue_prefix only") unless "@words" eq 'get issue_prefix';
  answer({key => 'issue_prefix', schema_version => 1, value => 'demo'}, 'demo');
}

if ($command eq 'update' || $command eq 'close') {
  my $id = shift @words;
  fail(1, "Error: an issue id is required") unless defined $id;
  my $issue = find_issue($id) or fail(1, "Error: resolving ID $id: no issue found matching \"$id\"");
  my $holder = $issue->{assignee} // '';
  if (defined(my $want = opt('if-assignee'))) {
    fail(13, "Error updating $id: assignee mismatch: $id is held by \"$holder\", expected \"$want\"")
      if $holder ne $want;
  }
  if (defined(my $want = opt('if-status'))) {
    fail(13, "Error updating $id: status mismatch: $id is $issue->{status}, expected $want")
      if $issue->{status} ne $want;
  }
  if ($command eq 'close') {
    fail(1, "cannot close $id: assignee is \"$holder\", actor is \"" . actor() . "\"; reclaim or use --force to override")
      if length $holder && $holder ne actor() && !opt('force');
    @$issue{qw(status closed_at close_reason)} = ('closed', now(), opt('reason') // 'Closed');
    event($issue, 'closed', new_value => $issue->{close_reason});
  } else {
    if (opt('claim')) {
      # bd's words: claimed (in progress), or only assigned.
      fail(1, $issue->{status} eq 'in_progress'
              ? "Error updating $id: issue already claimed by $holder"
              : "Error updating $id: issue already claimed: already assigned to \"$holder\" — coordinate with "
                . "the holder; if their claim is abandoned (crashed agent), lease expiry will surface it for bd reclaim")
        if length $holder && $holder ne actor();
      fail(1, "Error updating $id: issue is closed") if $issue->{status} eq 'closed';
      @$issue{qw(status assignee)} = ('in_progress', actor());
      event($issue, 'claimed', new_value => $json->encode({ assignee => actor(), status => 'in_progress' }));
    }
    my %changed;
    if (defined(my $status = opt('status'))) {
      $issue->{status} = $changed{status} = $status;
      delete @$issue{qw(closed_at close_reason)} unless $status eq 'closed';
    }
    $issue->{assignee} = $changed{assignee} = opt('assignee') if defined opt('assignee');
    if (defined(my $notes = opt('append-notes'))) {
      $issue->{notes} = $changed{notes} = length($issue->{notes} // '') ? "$issue->{notes}\n$notes" : $notes;
    }
    event($issue, 'updated', new_value => $json->encode(\%changed)) if %changed;
    my %labels = map { $_ => 1 } @{$issue->{labels}};
    for my $label (map { split /,/ } @{$opt{'add-label'} || []}) {
      event($issue, 'label_added', comment => "Added label: $label") unless $labels{$label};
      $labels{$label} = 1;
    }
    for my $label (map { split /,/ } @{$opt{'remove-label'} || []}) {
      event($issue, 'label_removed', comment => "Removed label: $label") if $labels{$label};
      delete $labels{$label};
    }
    $issue->{labels} = [sort keys %labels];
  }
  $issue->{updated_at} = now();
  save();
  answer([shown($issue)], ($command eq 'close' ? "✓ Closed $id" : "✓ Updated issue: $id"));
}
