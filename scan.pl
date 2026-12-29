#!/usr/bin/perl

use JSON;
use Data::Dumper;

my $logdir = "log";
my $outdir = "out";
my $graphplot = "graph.plot";
my $trendplot = "trend.plot";
my $compareplot = "4plots.plot";
my $commitbase = "https://github.com/curl/curl/commit";

# entries to store in each CSV
my $roundspergraph = 200;

# Use these many values for the moving average
my $movingaverage = 25;

# number of entries to store in the "full range" LTTB CSV file
my $numlttb = $roundspergraph;

# identifier for this run
my $id = int(rand(100000000));

# generate grouped pages with a set of graphs
my %groups = (
    'h1-parallel-speed' => 'http1,speed',
    'h1-parallel-mem' => 'http1,mem',
    'h1-parallel-cpu' => 'http1,cpu',
    'h1-parallel-upload-speed' => 'http1,speed',
    'h1-parallel-upload-mem' => 'http1,mem',
    'h1-parallel-upload-cpu' => 'http1,cpu',
    'h1-requests' => 'http1,parallel',
    'h1-req-mem' => 'http1,mem',
    'h1-req-cpu' => 'http1,cpu',

    'h2-parallel-speed' => 'http2,speed',
    'h2-parallel-mem' => 'http2,mem',
    'h2-parallel-cpu' => 'http2,cpu',
    'h2-parallel-upload-speed' => 'http2,speed',
    'h2-parallel-upload-mem' => 'http2,mem',
    'h2-parallel-upload-cpu' => 'http2,cpu',
    'h2-requests' => 'http2,parallel',
    'h2-req-mem' => 'http2,mem',
    'h2-req-cpu' => 'http2,cpu',

    'h3-parallel-speed' => 'http3,speed',
    'h3-parallel-mem' => 'http3,mem',
    'h3-parallel-cpu' => 'http3,cpu',
    'h3-parallel-upload-speed' => 'http3,speed',
    'h3-parallel-upload-mem' => 'http3,mem',
    'h3-parallel-upload-cpu' => 'http3,cpu',
    'h3-requests' => 'http3,parallel',
    'h3-req-mem' => 'http3,mem',
    'h3-req-cpu' => 'http3,cpu',

    'ftps-parallel-speed' => 'ftps,speed',
    'ftps-parallel-cpu' => 'ftps,cpu',
    'ftps-parallel-mem' => 'ftps,mem',

    'snprintf' => 'printf',
    'maprintf' => 'printf',
    'simplef' => 'printf',

    'easy-handle' => 'structs',
    'multi-handle' => 'structs',
    'connectdata' => 'structs',

    'b64enc' => 'encoders',
    'b64dec' => 'encoders',
    'urlencode' => 'encoders',
    'urldecode' => 'encoders',
    'mimeenc-base64' => 'encoders',
    'mimeenc-qp-text' => 'encoders',
    'mimeenc-qp-bin' => 'encoders',

    'dateparser' => 'parsers',
    'urlparser' => 'parsers',
    'numparser' => 'parsers',
    'respheaders' => 'http1,parsers',

    'wsrecv125' => 'websocket',
    'wsrecv1024' => 'websocket',
    'wssend125' => 'websocket',
    'wssend1024' => 'websocket',

    'wsuspeed' => 'speed,websocket',
    'wsumem' => 'mem,websocket',
    'wsucpu' => 'cpu,websocket',

    'curlsize' => 'size',
    'libcurlsize' => 'size',

    'cookierecv' => 'speed,cookies',
    );


opendir(my $dh, $logdir) || die "Can't open dir: $!";
my @logs = grep { /^perf.*\.log/ && -f "$logdir/$_" } readdir($dh);
closedir $dh;

sub median {
    my @a = @_;
    my @vals = sort {$a <=> $b} @a;
    my $len = @vals;
    if($len%2) { #odd?
        return $vals[int($len/2)];
    }
    else {
        #even
        return ($vals[int($len/2)-1] + $vals[int($len/2)])/2;
    }
}

sub p25 {
    my @a = @_;
    my @vals = sort {$a <=> $b} @a;
    my $i = scalar(@vals) * 0.25;
    return $vals[$i];
}

sub p75 {
    my @a = @_;
    my @vals = sort {$a <=> $b} @a;
    my $i = scalar(@vals) * 0.75;
    return $vals[$i];
}

sub minimum {
    my @a = @_;
    my @vals = sort {$a <=> $b} @a;
    return $vals[0];
}

sub maximum {
    my @a = @_;
    my @vals = sort {$b <=> $a} @a;
    return $vals[0];
}

sub mean {
    my @p = @_;

    if(!scalar(@p)) {
        # precaution
        return -1; # odd value
    }
    my $sum;
    for my $y (@p) {
        $sum += $y;
    }
    return $sum / scalar(@p);
}

sub stddev {
    my @p = @_;
    my $count = scalar @p;
    if($count < 2) {
        return 0; # can't be done
    }
    my $mean = mean(@p);
    my $sqsum = 0;
    foreach my $n (@p) {
        $sqsum += ($n - $mean) ** 2;
    }

    my $sample_std_dev = sqrt($sqsum / ($count - 1));
    return $sample_std_dev;
}

sub writecsv {
    my ($filename, $begin, $end, $oref) = @_;
    my $out = 0;

    if($begin < 0) {
        $end -= $begin;
        $begin = 0;
    }
    open(D, ">$outdir/$filename.csv");
    for my $i ($begin .. $end) {
        print D $$oref[$i];
        $out++;
    }
    close(D);
    return $out;
}

# store all data in a number of CSV files
sub storedata {
    my ($filename, $oref) = @_;
    my $csvi = 0;
    my $n = scalar(@$oref);

    do {
        writecsv("$csvi-$filename", $n - $roundspergraph, $n - 1, $oref);
        $n -= $roundspergraph;
        $csvi++;
    } while($n > 0);
}

sub storelttb {
    my ($filename, @o) = @_;

    # Helper to parse (X, Y) from a CSV row
    # Row format: index;name;minimum;median;maximum;mean;bar
    my $parse_pt = sub {
        my ($line) = @_;
        my @f = split /;/, $line;
        # X = index (col 0), Y = mean (col 5) or median (col 3)
        my $x = defined $f[0] ? $f[0] + 0 : 0;
        my $y = defined $f[5] && $f[5] ne '' ? $f[5] + 0 : ($f[3] // 0) + 0;
        return ($x, $y);
    };

    my $nin = scalar @o;

    my @sampled;

    # No downsampling needed if input has fewer or equal entries than requested
    if ($nin <= $numlttb || $numlttb < 3) {
        @sampled = @o;
        goto trendit; # skip to the trend line at once
    }

    # 1. Always keep the first point
    push @sampled, $o[0];
    my ($ax, $ay) = $parse_pt->($o[0]);

    # Calculate bucket size for the remaining intermediate points
    my $bucket_size = ($nin - 2) / ($numlttb - 2);

    # 2. Process each intermediate bucket
    for my $i (0 .. $numlttb - 3) {
        # Determine range of current bucket B_i
        my $range_start = int($i * $bucket_size) + 1;
        my $range_end   = int(($i + 1) * $bucket_size) + 1;
        $range_end = $nin - 1 if $range_end > $nin - 1;

        # Determine range of next bucket B_{i+1} to compute its center of mass
        # (C)
        my $next_start = int(($i + 1) * $bucket_size) + 1;
        my $next_end   = int(($i + 2) * $bucket_size) + 1;
        $next_end = $nin if $next_end > $nin;

        # Calculate average (center of mass) for next bucket B_{i+1}
        my ($avg_x, $avg_y, $count) = (0, 0, 0);
        for my $j ($next_start .. $next_end - 1) {
            my ($px, $py) = $parse_pt->($o[$j]);
            $avg_x += $px;
            $avg_y += $py;
            $count++;
        }

        if ($count > 0) {
            $avg_x /= $count;
            $avg_y /= $count;
        } else {
            ($avg_x, $avg_y) = $parse_pt->($o[-1]);
        }

        # Find point in current bucket B_i that maximizes triangle area (A, P,
        # C)
        my $max_area = -1;
        my $max_idx  = $range_start;

        for my $j ($range_start .. $range_end - 1) {
            my ($px, $py) = $parse_pt->($o[$j]);

            # Triangle area = 0.5 * | xA(yP - yC) + xP(yC - yA) + xC(yA - yP)
            my $area = abs($ax * ($py - $avg_y) +
                           $px * ($avg_y - $ay) +
                           $avg_x * ($ay - $py)) * 0.5;

            if ($area > $max_area) {
                $max_area = $area;
                $max_idx  = $j;
            }
        }

        # Select point with largest triangle area
        push @sampled, $o[$max_idx];

        # Set point A to the selected point for the next bucket iteration
        ($ax, $ay) = $parse_pt->($o[$max_idx]);
    }

    # 3. Always keep the last point
    push @sampled, $o[-1];

  trendit:
    
    # update the index numbers in first column
    my @u;
    my @u2;
    my $i = 0;
    my @meds;
    for my $s (@sampled) {
        my @f = split /;/, $s;
        push @meds, $f[3]; # the median value
        $s =~ s/^(\d+);//g; # strip the index
        push @u, "$i;$s"; # add new index
        $i++;
    }

    # do the Mann-Kendall Test + Sen's Slope
    my ($p_value, @trend) = mann_kendall_sens_slope(\@meds);

    # append the slope to data set
    for my $s (@u) {
        chomp $s;
        push @u2, sprintf "%s;%s\n", $s, shift @trend;
    }

    # Save reduced dataset
    open(D, ">$outdir/lt-$filename.csv") or die "Cannot open file: $!";
    print D @u2;
    close(D);

    return $p_value;
}

sub gencsv {
    my ($filename, $aref) = @_;
    my $index = 0;
    my $movingav;
    my @movingav;
    my @allv;
    my $prevc = "";
    my @vals;
    my @o;

    for my $key (sort keys %$aref) {
        my $commit = $git{$key};
        my $v;
        my $min;
        my $max;

        if($commit ne $prevc) {
            if($vals[0]) {
                $min = minimum(@vals);
                $v = median(@vals);
                $max = maximum(@vals);
                push @allv, @vals;
                undef @vals;
                push @vals, $aref->{$key};
            }
            else {
                # this is the first
                $prevc = $commit;
                push @vals, $aref->{$key};
                next;
            }
        }
        else {
            # the same commit as the previous, accumulate
            $prevc = $commit;
            push @vals, $aref->{$key};
            next;
        }

        push @movingav, $v;
        if(scalar(@movingav) > $movingaverage) {
            shift @movingav;
        }
        $movingav = mean(@movingav);

        push @o,
            sprintf "%u;%s;%s;%s;%s;%s;%s;%.2f\n", $index++, $gitalias{$prevc},
            $min, $v, $max, $movingav, "", mean(@allv);
        $prevc = $commit;
    }

    $min = minimum(@vals);
    $v = median(@vals);
    $max = maximum(@vals);
    push @movingav, $v;
    if(scalar(@movingav) > $movingaverage) {
        shift @movingav;
    }
    $movingav = mean(@movingav);

    push @o, sprintf "%u;%s;%s;%s;%s;%s;%s;%.2f\n", $index++, $gitalias{$prevc},
        $min, $v, $max, $movingav, "", mean(@allv);
    return @o;
}

sub gensvg {
    my ($filename, $suffix, $plots, $yformat) = @_;
    for (my $i = 0; $i < $plots; $i++) {
        system("gnuplot -c $graphplot $outdir/$i-$filename.csv \"$yformat\" > $outdir/$i-$filename-$suffix.svg");
    }
}

sub genfullsvg {
    my ($filename, $suffix, $yformat) = @_;
    system("gnuplot -c $graphplot $outdir/$filename.csv \"$yformat\" > $outdir/$filename-$suffix.svg");
}

sub gentrendsvg {
    my ($filename, $suffix) = @_;
    system("gnuplot -c $trendplot $outdir/lt-$filename.csv > $outdir/tr-$filename-$suffix.svg");
}

sub genpercent {
    my ($filename, $suffix, $p0, $p25, $p50, $p75, $p100, $aver) = @_;
    system("gnuplot -c horizontal.plot $p0 $p25 $p50 $p75 $p100 $aver > $outdir/$filename-$suffix.svg");
}

sub compare {
    my ($id) = @_;
    my @out;
    push @out, <<EOF
<p>
Compares parallel download tests for different protocols.

EOF
        ;

    my @protos = ("h1", "h2", "h3", "ftps");
    my @linkprotos = ("ftps", "h1", "h2", "h3");

    for my $which ("cpu", "speed", "mem") {
        my %rows;
        my %seen;

        for my $p (@protos) {
            my $f = "$outdir/0-$p-parallel-$which.csv";
            open(my $fh, "<", $f) || next;
            while(<$fh>) {
                if(/^[^;]*;((R\d+);.*)/s) {
                    my ($rest, $round) = ($1, $2);
                    if(!exists $rows{$p}{$round}) {
                        $rows{$p}{$round} = $rest;
                        $seen{$round}++;
                    }
                }
            }
            close($fh);
        }

        my @common = sort {
            my ($an) = $a =~ /^R(\d+)$/;
            my ($bn) = $b =~ /^R(\d+)$/;
            $an <=> $bn;
        } grep { $seen{$_} == scalar(@protos) } keys %seen;

        push @out, "<h2>$which</h2>\n";
        for my $p (@linkprotos) {
            push @out, "<a href=\"$p-parallel-$which.html\">$p</a>, \n";
        }

        my @genfiles;
        for my $p (@protos) {
            my $gen = "$outdir/0-$p-parallel-$which.csv.compare";
            push @genfiles, $gen;
            open(my $fh, ">", $gen) || next;
            my $count = 0;
            for my $c (@common) {
                print $fh "$count;$rows{$p}{$c}";
                $count++;
            }
            close($fh);
        }

        if(@common) {
            my $args = join(" ", @genfiles);
            system("gnuplot -c $compareplot $args > $outdir/compare-$which-$id.svg");
            push @out, "<img src=\"compare-$which-$id.svg\">\n";
        }
    }

    return @out;
}

sub deltaopinion {
    my ($delta, $which) = @_;
    if($which eq "exact") {
        return "";
    }
    if($delta) {
        my $m = $delta;
        if($which eq "lower") {
            $m *= -1;
        }
        if($m < 0) {
            return "current results are BETTER";
        }
        return "current results are worse";
    }
    return "";
}

my %alltests;
my @testorder;
my %testpage;

sub showval {
    my ($val, $decimals) = @_;
    my $v;
    my $sign = "";
    if($val < 0) {
        $sign = "-";
        $val = abs($val);
    }
    if(!$decimals) {
        $v = int($val);
    }
    else {
        $v = sprintf "%.${decimals}f", $val;
    }
    if($v < 1000000) {
        # less than a million
        return "$sign$v";
    }
    elsif(($v/1000000) < 1000) {
        my $s = sprintf("%.2f", $val / 1000000);
        return "$sign$v ($s M)";
    }
    else {
        my $s = sprintf("%.2f", $val / 1000000000);
        return "$sign$v ($s G)";
    }
}

sub showdocs {
    my ($test) = @_;
    open(D, "<describe-tests.conf");
    my $m = 0;
    my @out;
    while(<D>) {
        if($m && /^\[/) {
            # we are done
            last;
        }
        elsif(/^\[$test\]/) {
            $m = 1; # this is us
        }
        elsif($m) {
            push @out, $_;
        }
    }
    close(D);
    return @out;
}

sub mann_kendall_sens_slope {
    my ($data_ref) = @_;
    
    return undef unless defined $data_ref && @$data_ref >= 2;

    my $n = scalar @$data_ref;
    my $num_pairs = $n * ($n - 1) / 2;

    my $S = 0;
    my @slopes;
    $#slopes = $num_pairs - 1;
    my $pair_idx = 0;

    # 1. Compute S statistic and collect pairwise slopes
    for (my $i = 0; $i < $n - 1; $i++) {
        for (my $j = $i + 1; $j < $n; $j++) {
            my $diff = $data_ref->[$j] - $data_ref->[$i];

            if    ($diff > 0) { $S += 1; }
            elsif ($diff < 0) { $S -= 1; }

            $slopes[$pair_idx++] = $diff / ($j - $i);
        }
    }

    # 2. Tie correction factor
    my %tie_counts;
    $tie_counts{$_}++ for @$data_ref;

    my $tie_correction = 0;
    while (my ($val, $count) = each %tie_counts) {
        if ($count > 1) {
            $tie_correction += $count * ($count - 1) * (2 * $count + 5);
        }
    }

    # 3. Variance and Z statistic
    my $var_S = ($n * ($n - 1) * (2 * $n + 5) - $tie_correction) / 18.0;

    my $Z = 0;
    if ($var_S > 0) {
        if    ($S > 0) { $Z = ($S - 1.0) / sqrt($var_S); }
        elsif ($S < 0) { $Z = ($S + 1.0) / sqrt($var_S); }
    }

    my $p_value = POSIX::erfc(abs($Z) / sqrt(2.0));

    # 4. Sen's Slope (m)
    @slopes = sort { $a <=> $b } @slopes;

    my $median_slope;
    my $mid = int($num_pairs / 2);
    if ($num_pairs % 2 == 1) {
        $median_slope = $slopes[$mid];
    } else {
        $median_slope = ($slopes[$mid - 1] + $slopes[$mid]) / 2.0;
    }

    # 5. Calculate Intercept (c) = median(y_i - m * i)
    my @intercept_candidates;
    for (my $i = 0; $i < $n; $i++) {
        push @intercept_candidates, $data_ref->[$i] - ($median_slope * $i);
    }
    @intercept_candidates = sort { $a <=> $b } @intercept_candidates;

    my $intercept;
    my $mid_n = int($n / 2);
    if ($n % 2 == 1) {
        $intercept = $intercept_candidates[$mid_n];
    } else {
        $intercept = ($intercept_candidates[$mid_n - 1] + $intercept_candidates[$mid_n]) / 2.0;
    }

    # 6. Generate Y values array for plotting the trend line
    my @trend_line;
    for (my $i = 0; $i < $n; $i++) {
        push @trend_line, sprintf("%.3f", $median_slope * $i + $intercept);
    }

# A P-value less than 0.05 => "the trend is statistically significant"
    
#    return {
#        S          => $S,
#        var_S      => $var_S,
#        Z          => $Z,
#        p_value    => $p_value,
#        sens_slope => $median_slope,
#        intercept  => $intercept,
#        trend_line => \@trend_line, # Array of Y points corresponding to each X index
#    };
    return ($p_value, @trend_line);
}

my %unit2dec = (
    'CPU%' => 3,
    'nanoseconds' => 2,
    'microseconds' => 2,
    'seconds' => 3,
    );

# data-point to yformat, default is "%.2s %c" if not set here
my %yformatdata = (
    'libcurlsize' => '%.0f', # plain as-is no decimals
    'curlsize' => '%.0f',
    'easy-handle' => '%.0f',
    'multi-handle' => '%.0f',
    'connectdata' => '%.0f',
    'single-numallocs' => '%.1s %c',
    'h1rate-speed' => '%.4s %c',
    'single-maxalloc' => '%.0f',
    );

my @history;

sub show {
    my ($name, $which, $filename, $unit, %a) = @_;

    my ($p0, $p25, $p50, $p75, $p100);
    my $mean;
    my $decimals = $unit2dec{$unit};
    my @out;
    push @out, "<h2>$name <a name=\"$filename\" href=\"$filename.html\">($filename)</a></h2>";
    push @out, "<details><summary>Data</summary>\n";
    push @out, "$which is better, $unit\n";
    $p0 = minimum(values %a);
    $p25 = p25(values %a);
    $p50 = median(values %a);
    $p75 = p75(values %a);
    $p100 = maximum(values %a);
    $mean = mean(values %a);
    my $std = stddev(values %a);

    my @o = gencsv($filename, \%a);
    storedata($filename, \@o);
    my $p_value = storelttb($filename, @o);

    # the last moving average value
    my @last = split(/;/, $o[-1]);
    my $movingav = $last[5];

    my $mdec = $decimals;
    if(($decimals < 2) && (($mean < 10000) || ($movingav < 10000))) {
        # for small values we want decimails for the mean and moving
        $mdec = 2;
    }
    
    push @out, "<pre>\n";
    push @out, sprintf "%u samples, %u rounds\n", scalar(values %a), scalar(@o);
    push @out, sprintf "P0:      %s\n", showval($p0, $decimals);
    push @out, sprintf "P25:     %s\n", showval($p25, $decimals);
    push @out, sprintf "P50:     %s\n", showval($p50, $decimals);
    push @out, sprintf "P75:     %s\n", showval($p75, $decimals);
    push @out, sprintf "P100:    %s\n", showval($p100, $decimals);
    push @out, sprintf "Mean:    %s\n", showval($mean, $mdec);
    push @out, sprintf "Moving:  %s", showval($movingav, $mdec);
    if($mean) {
        my $mdiff = $movingav - $mean;
        push @out, sprintf ", %.2f%% from mean",  $mdiff * 100 / $mean;

        $mdeltas{$filename} = sprintf "%.2f;%.2f",
            $mdiff * 100 / $mean, $std * 100 / $mean;
    }
    push @out, sprintf "\nStd dev: %s", showval($std, $mdec);
    if($mean) {
        push @out, sprintf ", %.2f%% of mean",  $std * 100 / $mean;
    }
    push @out, sprintf "\nSpan:    +-%s", showval(($p100 - $p0)/2, $mdec);
    if($mean) {
        push @out, sprintf ", %.2f%% of mean", ($p100 - $p0)/2 * 100 / $mean;
    }
    push @out, "\n";
    push @out, "</pre></details>\n";

    # gnutplot format y specifier
    my $yformat = "%.2s %c";
    if($yformatdata{$filename}) {
        $yformat = $yformatdata{$filename};
    }
    
    gensvg($filename, $id, scalar(@o) / $roundspergraph, $yformat);
    if(scalar(@o) > $roundspergraph) {
        genfullsvg("lt-$filename", $id, $yformat);
    }

    if(scalar(@o) > 10) {
        gentrendsvg($filename, $id);
    }
    genpercent("p-$filename", $id, 0+$p0, 0+$p25, 0+$p50, 0+$p75, 0+$p100, 0+$mean);

    my $f = scalar(@o) - $roundspergraph;
    if($f < 0) {
        $f = 0;
    }
    my $shows = $roundspergraph;
    if($shows > scalar(@o)) {
        $shows = scalar(@o);
    }

    push @out, "<details open>";
    push @out, sprintf "<summary>Most recent $shows rounds</summary>\n",
        $f, scalar(@o) - 1;
    push @out, "<img src=\"0-$filename-$id.svg\">\n";

    my $gname = $groups{$filename};
    if($gname) {
        # add this to the group displays
        my @a = split(/,/, $gname);
        for my $g (@a) {
            open(F, ">>$outdir/$g.html");
            print F "<h2>$name</h2>\n";
            print F "<img src=\"0-$filename-$id.svg\">\n";
            close(F);
        }
    }
    push @out, "</details>\n";

    if(scalar(@o) > $roundspergraph) {
        push @history, "<h2>$name <a name=\"$filename\" href=\"$filename.html\">($filename)</a></h2>";
        push @history, "<details><summary>Most recent $shows rounds</summary>".
            "<img src=\"0-$filename-$id.svg\"></details>\n";
        my $n = scalar(@o);
        my $img = 1;
        # $i is the last build shown per image
        for (my $i = scalar(@o) - $roundspergraph - 1; $i >= 0; $i -= $roundspergraph) {
            my $first = $i - $roundspergraph + 1;
            my $end = $i;
            if($first < 0) {
                $end -= $first;
                $first = 0;
            }
            push @history, sprintf "<details><summary>Round %u - %u (of %u)</summary>\n",
                $first, $end, scalar(@o);
            push @history, "<img src=\"$img-$filename-$id.svg\">\n";
            push @history, "</details>\n";
            $img++;
        }
    }

    push @out, "<details><summary>Description</summary>\n";
    push @out, showdocs($filename);
    push @out, "</details>\n";

    push @out, "<details><summary>Data distribution</summary>\n";
    push @out, "<p><img src=\"p-$filename-$id.svg\">\n";
    push @out, "</details>\n";

    if(scalar(@o) > $roundspergraph) {
        push @out, "<details><summary>Full range</summary>\n";
        push @out, "<p>Downsamples the entire set to $numlttb data points.\n";
        push @out, "<img src=\"lt-$filename-$id.svg\">\n";
        push @out, "</details>\n";
    }
    if(scalar(@o) > 10) {
        push @out, <<END
<details><summary>Trend</summary>
<p>
 Draws a trend-line for the full range set. The trend is only considered
 statistically significant if the P value is less than 0.05.
END
            ;
            
        push @out, sprintf "Mann-Kendall says: statistically %s (P: %.4f)\n",
            $p_value < 0.05 ? "SIGNIFICANT" : "insignificant",
            $p_value;
        push @out, "<img src=\"tr-$filename-$id.svg\">\n";
        push @out, "</details>\n";
    }
    $alltests{$filename} = $name;
    push @testorder, $filename;
    $testpage{$filename} = \@out;
    return @out;
}

my @curlv;
my %curlv_by_scan;
my @confopts;

sub scorecard_dldata {
    my (@json) = @_;
    my $j = decode_json(join("", @json));
    my $speed = $$j{'downloads'}{'rows'}[0][1]{'val'};
    my $bytes = $$j{'downloads'}{'rows'}[0][1]{'stats'}{'rss-max'};
    my $cpu = $$j{'downloads'}{'rows'}[0][1]{'stats'}{'cpu'};
    if(!$bytes) {
        # try the old
        $bytes = $$j{'downloads'}{'rows'}[0][1]{'stats'}{'rss'};
    }
    return (0+$speed, 0+$bytes, 0+$cpu);
}

sub scorecard_uldata {
    my (@json) = @_;
    my $j = decode_json(join("", @json));
    my $speed = $$j{'uploads'}{'rows'}[0][1]{'val'};
    my $bytes = $$j{'uploads'}{'rows'}[0][1]{'stats'}{'rss-max'};
    my $cpu = $$j{'uploads'}{'rows'}[0][1]{'stats'}{'cpu'};
    if(!$bytes) {
        $bytes = $$j{'uploads'}{'rows'}[0][1]{'stats'}{'rss'};
    }
    return (0+$speed, 0+$bytes, 0+$cpu);
}

sub scorecard_req {
    my (@json) = @_;
    my $j = decode_json(join("", @json));
    my $speed = $$j{'requests'}{'rows'}[0][2]{'val'};
    my $bytes = $$j{'requests'}{'rows'}[0][2]{'stats'}{'rss-max'};
    my $cpu = $$j{'requests'}{'rows'}[0][2]{'stats'}{'cpu'};
    if(!$bytes) {
        $bytes = $$j{'requests'}{'rows'}[0][2]{'stats'}{'rss'};
    }
    return (0+$speed, 0+$bytes, 0+$cpu);
}

sub scorecard_limitrate {
    my (@json) = @_;
    my $j = decode_json(join("", @json));
    my $speed = $$j{'downloads'}{'rows'}[0][1]{'val'};
    my $cpu = $$j{'downloads'}{'rows'}[0][1]{'stats'}{'cpu'};
    return (0+$speed, 0+$cpu);
}

# commit hash to date lookup
my %when;

sub builddetails {
    my ($numrounds) = @_;
    open(G, "<$outdir/git-hashes") || return;
    my %desc;
    my %order;
    my @log;
    my $age = 0;
    while(<G>) {
        if(/^([^ ]*) (.*)/) {
            my ($hash, $desc) = ($1, $2);
            push @log, $hash;
            $desc =~ s/\</&lt;/g;
            $desc =~ s/\>/&gt;/g;
            $desc{$hash} = $desc;
            if($gitcommits{$hash}) {
                $order{$hash} = $age;
                $age++;
            }
        }
    }
    close(G);
    my %tag;
    open(G, "<$outdir/git-tags");
    # 400fffa90f (tag: curl-8_17_0)
    while(<G>) {
        if(/^([0-9a-f]+) \(tag: ([^\)]+)/) {
            $tag{$1} = $2;
        }
    }
    close(G);
    open(D, "<$outdir/git-dates");
    # 400fffa90f Tue, 22 Dec 2026 08:08:53 +0100
    while(<D>) {
        if(/^([0-9a-f]+) (.+)/) {
            $when{$1} = $2;
        }
    }
    close(D);
    print "<details><summary>$numrounds rounds</summary>\n";
    my $index;

    my $oldest = $inorder[0];
    
    for my $c (@log) {
        my $t = $tag{$c}; # if any
        if($t) {
            # Backhand Index Pointing Right Emoji
            printf "<br>&\#x1F449; <a href=\"%s/%s\"><b>$t</b>\n",
                $commitbase, $c;
        }
        if($gitcommits{$c}) {
            printf "<br><a href=\"%s/%s\">%s</a> %s (%u builds, %s)\n",
                $commitbase, $c, $gitalias{$c}, $desc{$c},
                $gitcommits{$c},
                $when{$c};
        }
        else {
            printf "<br> <a href=\"%s/%s\">&#x1F517;</a> %s \n",
                $commitbase, $c, $desc{$c};
        }
        if($c eq $oldest) {
            # end now
            last;
        }
    }

    print "</details>\n";

}

# transfer speed bytes/sec
my $lowspeed = 1000000; # below this value is an error
# requests/second
my $lowreq = 1000; # below this value is an error

my $firststamp;

sub single {
    my ($log) = @_;
    open(F, "<$log") || return;
    my @h1pj;
    my @h2pj;
    my @h3pj;
    my @ftpspj;
    my @h1rj;
    my @h2rj;
    my @h3rj;
    my @h1puj;
    my @h2puj;
    my @h3puj;
    my @h1rate;
    my @wsupload;
    my $git = "";
    my $scan = "";
    my $buildstart;
    my $builddone;
    my @cur_curlv;

    # always just keep the latest of these
    undef @confopts;

    while(<F>) {
        if(!$scan && /^(.*) git pull/) {
            $scan = $1;
            $firststamp = $scan if(!$firststamp);
        }
        elsif(/^(.*) done\n/) {
            $done = $1;
        }
        elsif(/^100G: bytes\/sec: ([0-9.]+)/) {
            $h1serial{$scan} = $1;
        }
        elsif(/^mem: Maximum allocated: ([0-9.]+)/) {
            $maxalloc{$scan} = $1;
        }
        elsif(/^mem: Allocations: ([0-9.]+)/) {
            $allocations{$scan} = $1;
        }
        elsif(/^b64enc: Time\/loop: ([0-9.]+) ns/) {
            $b64enc{$scan} = $1;
        }
        elsif(/^b64dec: Time\/loop: ([0-9.]+) ns/) {
            $b64dec{$scan} = $1;
        }
        elsif(/^urlparser: Time\/URL: ([0-9.]+) ns/) {
            $urlparser{$scan} = $1;
        }
        elsif(/^dateparser: Time\/date: ([0-9.]+) ns/) {
            $dateparser{$scan} = $1;
        }
        elsif(/^numparser: Time\/num:  ([0-9.]+) ns/) {
            $numparser{$scan} = $1;
        }
        elsif(/^snprintf: Time\/loop: ([0-9.]+) ns/) {
            $snprintf{$scan} = $1;
        }
        elsif(/^maprintf: Time\/loop: ([0-9.]+) ns/) {
            $maprintf{$scan} = $1;
        }
        elsif(/^simplef: Time\/loop: ([0-9.]+) ns/) {
            $simplef{$scan} = $1;
        }
        elsif(/^urlenc: Time\/loop: ([0-9.]+) ns/) {
            $urlenc{$scan} = $1;
        }
        elsif(/^urldec: Time\/loop: ([0-9.]+) ns/) {
            $urldec{$scan} = $1;
        }
        elsif(/^respheaders: many.* ([0-9.]+) ns/) {
            $respheaders{$scan} = $1;
        }
        elsif(/^wsrecv: 125 .*?([0-9.]+) ns/) {
            $wsrecv125{$scan} = $1;
        }
        elsif(/^wsrecv: 1024 .*?([0-9.]+) ns/) {
            $wsrecv1024{$scan} = $1;
        }
        elsif(/^wssend: 125 .*?([0-9.]+) ns/) {
            $wssend125{$scan} = $1;
        }
        elsif(/^wssend: 1024 .*?([0-9.]+) ns/) {
            $wssend1024{$scan} = $1;
        }
        elsif(/^cookierecv: .*?([0-9.]+) ns/) {
            $cookierecv{$scan} = $1;
        }
        elsif(/^findeasyopt: by_name .*?([0-9.]+) ns/) {
            $optbyname{$scan} = $1;
        }
        elsif(/^findeasyopt: by_id .*?([0-9.]+) ns/) {
            $optbyid{$scan} = $1;
        }
        elsif(/^mimeenc: base64 .*? ([0-9.]+) us\/loop/) {
            $mimeenc_base64{$scan} = $1;
        }
        elsif(/^mimeenc: qp-text .*? ([0-9.]+) us\/loop/) {
            $mimeenc_qptext{$scan} = $1;
        }
        elsif(/^mimeenc: qp-bin .*? ([0-9.]+) us\/loop/) {
            $mimeenc_qpbin{$scan} = $1;
        }
        elsif(/^curlsize: .* dast dast ([0-9]+)/) {
            $curlsize{$scan} = $1;
        }
        elsif(/^libcurlsize: .* dast dast ([0-9]+)/) {
            $libcurlsize{$scan} = $1;
        }
        elsif(/^h1p:(.*)/) {
            push @h1pj, $1; # json
        }
        elsif(/^h2p:(.*)/) {
            push @h2pj, $1;
        }
        elsif(/^h3p:(.*)/) {
            push @h3pj, $1;
        }
        elsif(/^ftpsp:(.*)/) {
            push @ftpspj, $1; # json
        }
        elsif(/^h1req:(.*)/) {
            push @h1rj, $1; # json
        }
        elsif(/^h2req:(.*)/) {
            push @h2rj, $1;
        }
        elsif(/^h3req:(.*)/) {
            push @h3rj, $1;
        }
        elsif(/^h1pu:(.*)/) {
            push @h1puj, $1; # json
        }
        elsif(/^h2pu:(.*)/) {
            push @h2puj, $1;
        }
        elsif(/^h3pu:(.*)/) {
            push @h3puj, $1;
        }
        elsif(/^h1rate:(.*)/) {
            push @h1rate, $1;
        }
        elsif(/^wsupload:(.*)/) {
            push @wsupload, $1;
        }
        elsif(/^git commit: (.*)/) {
            $git{$scan} = $1;
        }
        elsif(/^curl-V: (.*)/) {
            my $line = $1;
            $line =~ s/\r$//;
            push @cur_curlv, $line;
        }
        elsif(/^confopts: (.*)/) {
            push @confopts, $1;
        }
        elsif(/^(.+?) (\d+|) *configure non-debug/) {
            $buildstart = $1;
            $buildstartns = $2;
        }
        elsif(/^(.+?) (\d+|) *make -C tests/) {
            $builddone = $1;
            $builddonens = $2;
        }
        elsif(/^structs: (.*)\t(\d+)\t\d*/) {
            my ($struct, $size) = ($1,$2);
            if($struct eq "Curl_easy") {
                $curleasy{$scan} = $size;
            }
            elsif($struct eq "Curl_multi") {
                $curlmulti{$scan} = $size;
            }
            elsif($struct eq "connectdata") {
                $connectdata{$scan} = $size;
            }
        }
    }
    close(F);

    if(@cur_curlv && $cur_curlv[0] =~ /^curl /) {
        @curlv = @cur_curlv;
        $curlv_by_scan{$scan} = join("\n", @cur_curlv) if $scan;
    }

    # Downloads
    if($h1pj[0]) {
        my ($speed, $mem, $cpu) = scorecard_dldata(@h1pj);
        if($speed > $lowspeed) {
            $h1p{$scan} = $speed;
            $h1pbytes{$scan} = $mem;
            $h1pcpu{$scan} = $cpu;
        }
    }
    if($h2pj[0]) {
        my ($speed, $mem, $cpu) = scorecard_dldata(@h2pj);
        if($speed > $lowspeed) {
            $h2p{$scan} = $speed;
            $h2pbytes{$scan} = $mem;
            $h2pcpu{$scan} = $cpu;
        }
    }
    if($h3pj[0]) {
        my ($speed, $mem, $cpu) = scorecard_dldata(@h3pj);
        if($speed > $lowspeed) {
            $h3p{$scan} = $speed;
            $h3pbytes{$scan} = $mem;
            $h3pcpu{$scan} = $cpu;
        }
    }
    if($ftpspj[0]) {
        my ($speed, $mem, $cpu) = scorecard_dldata(@ftpspj);
        if($speed > $lowspeed) {
            $ftpsp{$scan} = $speed;
            $ftpspbytes{$scan} = $mem;
            $ftpspcpu{$scan} = $cpu;
        }
    }

    # Uploads
    if($h1puj[0]) {
        my ($speed, $mem, $cpu) = scorecard_uldata(@h1puj);
        if($speed > $lowspeed) {
            $h1pu{$scan} = $speed;
            $h1pubytes{$scan} = $mem;
            $h1pucpu{$scan} = $cpu;
        }
    }

    if($h2puj[0]) {
        my ($speed, $mem, $cpu) = scorecard_uldata(@h2puj);
        if($speed > $lowspeed) {
            $h2pu{$scan} = $speed;
            $h2pubytes{$scan} = $mem;
            $h2pucpu{$scan} = $cpu;
        }
    }

    if($h3puj[0]) {
        my ($speed, $mem, $cpu) = scorecard_uldata(@h3puj);
        if($speed > $lowspeed) {
            $h3pu{$scan} = $speed;
            $h3pubytes{$scan} = $mem;
            $h3pucpu{$scan} = $cpu;
        }
    }
    # Requests
    if($h1rj[0]) {
        my ($speed, $mem, $cpu) = scorecard_req(@h1rj);
        if($speed > $lowreq) {
            $h1r{$scan} = $speed;
            $h1rbytes{$scan} = $mem;
            $h1rcpu{$scan} = $cpu;
        }
    }
    if($h2rj[0]) {
        my ($speed, $mem, $cpu) = scorecard_req(@h2rj);
        if($speed > $lowreq) {
            $h2r{$scan} = $speed;
            $h2rbytes{$scan} = $mem;
            $h2rcpu{$scan} = $cpu;
        }
    }
    if($h3rj[0]) {
        my ($speed, $mem, $cpu) = scorecard_req(@h3rj);
        if($speed > $lowreq) {
            $h3r{$scan} = $speed;
            $h3rbytes{$scan} = $mem;
            $h3rcpu{$scan} = $cpu;
        }
    }
    if($h1rate[0]) {
        my ($speed, $cpu) = scorecard_limitrate(@h1rate);
        if($speed > $lowspeed) {
            $h1limitrate{$scan} = $speed;
            $h1limitcpu{$scan} = $cpu;
        }
    }
    if($wsupload[0]) {
        my ($speed, $mem, $cpu) = scorecard_uldata(@wsupload);
        if($speed > $lowspeed) {
            $wsuspeed{$scan} = $speed;
            $wsumem{$scan} = $mem;
            $wsucpu{$scan} = $cpu;
        }

    }

    if($buildstart && $builddone) {
        # get the build time in seconds
        $buildtime{$scan} = `date +%s -d "$builddone"` -
            `date +%s -d "$buildstart"`;
        # then adjust with the nanoseconds, when available:
        $buildtime{$scan} += ($builddonens - $buildstartns) / 1000000000;
    }
}

for my $l (sort @logs) {
    single("$logdir/$l");
}

my $gitcommits;
my $short = 0;
for my $c (sort keys %git) {
    $gitcommits{$git{$c}}++;
    if($gitcommits{$git{$c}} == 1) {
        push @inorder, $git{$c};
        $gitalias{$git{$c}} = sprintf("R%u", $short);
        $short++;
    }
}

my $numrounds = scalar(keys %gitcommits);

my @curlv_changes;
{
    my $prev_curlv = "";
    for my $scan (sort keys %git) {
        my $v = $curlv_by_scan{$scan};
        next if(!defined $v || $v eq "");
        my $commit = $git{$scan};
        my $round = $gitalias{$commit};
        if($v ne $prev_curlv) {
            push @curlv_changes, {
                first_round  => $round,
                first_commit => $commit,
                last_round   => $round,
                last_commit  => $commit,
                scan         => $scan,
                builds       => 1,
                output       => $v,
                prev_output  => $prev_curlv eq "" ? undef : $prev_curlv,
            };
            $prev_curlv = $v;
        }
        else {
            $curlv_changes[-1]{last_round}  = $round;
            $curlv_changes[-1]{last_commit} = $commit;
            $curlv_changes[-1]{builds}++;
        }
    }
}

sub html_escape {
    my ($s) = @_;
    $s =~ s/&/&amp;/g;
    $s =~ s/</&lt;/g;
    $s =~ s/>/&gt;/g;
    return $s;
}

sub curlv_line_key {
    my ($line, $idx) = @_;
    if($line =~ /^curl /) {
        return "curl";
    }
    elsif($line =~ /^([A-Za-z0-9_-]+:)/) {
        return $1;
    }
    return "line-$idx";
}

sub curlv_diff_html {
    my ($prev, $curr) = @_;
    my @clines = split(/\n/, $curr);

    if(!defined $prev) {
        my $html = join("<br>\n", map { html_escape($_) } @clines);
        return ("", $html);
    }

    my @plines = split(/\n/, $prev);
    my %pmap;
    my @pkey_order;
    for my $i (0 .. $#plines) {
        my $k = curlv_line_key($plines[$i], $i);
        $pmap{$k} = $plines[$i];
        push @pkey_order, $k;
    }

    my %cseen;
    my @changes;
    my @html_lines;

    for my $i (0 .. $#clines) {
        my $cline = $clines[$i];
        my $k = curlv_line_key($cline, $i);
        $cseen{$k} = 1;

        if(!exists $pmap{$k}) {
            push @html_lines, "<b>" . html_escape($cline) . "</b>";
            push @changes, "+" . html_escape($cline);
            next;
        }

        my $pline = $pmap{$k};
        if($cline eq $pline) {
            push @html_lines, html_escape($cline);
            next;
        }

        my @ptoks = split(/\s+/, $pline);
        my @ctoks = split(/\s+/, $cline);
        my %pset = map { $_ => 1 } @ptoks;
        my %cset = map { $_ => 1 } @ctoks;

        my @removed = grep { !$cset{$_} } @ptoks;
        my @added   = grep { !$pset{$_} } @ctoks;

        my @line_html;
        for my $t (@ctoks) {
            my $et = html_escape($t);
            if(!$pset{$t}) {
                push @line_html, "<b>$et</b>";
            }
            else {
                push @line_html, $et;
            }
        }
        push @html_lines, join(" ", @line_html);

        my %used_rem;
        my %used_add;

        # Pair curl version token (second word on the "curl ..." line)
        if($k eq "curl" && defined $ptoks[1] && defined $ctoks[1] &&
           $ptoks[1] ne $ctoks[1]) {
            my ($ridx) = grep { $removed[$_] eq $ptoks[1] } (0 .. $#removed);
            my ($aidx) = grep { $added[$_] eq $ctoks[1] } (0 .. $#added);
            if(defined $ridx && defined $aidx) {
                push @changes, "curl " . html_escape($removed[$ridx]) .
                    " &rarr; " . html_escape($added[$aidx]);
                $used_rem{$ridx} = 1;
                $used_add{$aidx} = 1;
            }
        }

        # Pair name/version library tokens
        my %added_by_prefix;
        for my $idx (0 .. $#added) {
            next if $used_add{$idx};
            if($added[$idx] =~ /^([^\/]+)\//) {
                $added_by_prefix{$1} = $idx unless exists $added_by_prefix{$1};
            }
        }
        for my $ridx (0 .. $#removed) {
            next if $used_rem{$ridx};
            if($removed[$ridx] =~ /^([^\/]+)\// &&
               exists $added_by_prefix{$1}) {
                my $aidx = $added_by_prefix{$1};
                if(!$used_add{$aidx}) {
                    push @changes, html_escape($removed[$ridx]) .
                        " &rarr; " . html_escape($added[$aidx]);
                    $used_rem{$ridx} = 1;
                    $used_add{$aidx} = 1;
                }
            }
        }

        my @rem_left = map { $removed[$_] } grep { !$used_rem{$_} } (0 .. $#removed);
        my @add_left = map { $added[$_]   } grep { !$used_add{$_} } (0 .. $#added);

        if(@rem_left == 1 && @add_left == 1 &&
           ($k eq "curl" || $k eq "Release-Date:")) {
            my $prefix = ($k eq "Release-Date:") ? "Release-Date: " : "";
            push @changes, $prefix . html_escape($rem_left[0]) .
                " &rarr; " . html_escape($add_left[0]);
        }
        else {
            for my $r (@rem_left) {
                push @changes, "-" . html_escape($r);
            }
            for my $a (@add_left) {
                push @changes, "+" . html_escape($a);
            }
        }
    }

    for my $k (@pkey_order) {
        if(!$cseen{$k}) {
            push @changes, "-" . html_escape($pmap{$k});
        }
    }

    my $summary = @changes ? join(", ", @changes) : "reordered";
    return ($summary, join("<br>\n", @html_lines));
}

sub curlv_table {
    return "" if(!@curlv_changes);
    my @out;
    push @out, "<table style=\"border-collapse: collapse;\">\n";
    for my $i (reverse 0 .. $#curlv_changes) {
        my $e = $curlv_changes[$i];
        my ($summary, $vhtml) = curlv_diff_html($e->{prev_output}, $e->{output});
        my $rounds;
        if($e->{first_round} eq $e->{last_round}) {
            $rounds = sprintf "<a href=\"%s/%s\">%s</a>",
                $commitbase, $e->{first_commit}, $e->{first_round};
        }
        else {
            $rounds = sprintf "<a href=\"%s/%s\">%s</a> &ndash; <a href=\"%s/%s\">%s</a>",
                $commitbase, $e->{first_commit}, $e->{first_round},
                $commitbase, $e->{last_commit}, $e->{last_round};
        }
        my $bstr = $e->{builds} == 1 ? "1 build" : "$e->{builds} builds";
        my $border = $i < $#curlv_changes ? ' style="border-top: 1px solid #ccc;"' : "";
        push @out, "<tr$border>\n";
        push @out, "<td style=\"vertical-align: top; white-space: nowrap; padding: 0.5em 1em 0.5em 0;\">";
        push @out, "<b>$rounds</b><br><small>$e->{scan}<br>($bstr)</small></td>\n";
        push @out, "<td style=\"vertical-align: top; padding: 0.5em 0;\">";
        if($summary ne "") {
            push @out, "<div><b>Changed:</b> $summary</div>\n";
        }
        elsif(@curlv_changes > 1) {
            push @out, "<div><i>Initial</i></div>\n";
        }
        push @out, "<code>$vhtml</code></td>\n";
        push @out, "</tr>\n";
    }
    push @out, "</table>\n";
    return join("", @out);
}

my $curlv_html = curlv_table();

my $numlogs = scalar(@logs);
use POSIX qw(strftime);
my @now = gmtime;
my $now = strftime "%Y-%m-%d %H:%M:%S UTC", @now;

# in number of days:
my $buildperiod= sprintf "%.1f",
    (`date -d "$done" +%s` - `date -d "$firststamp" +%s`) / (3600 * 24);

sub head {
    my @o;
    push @o, <<HEAD
<h1>curl performance tests</h1>

<div style="float: right">
<a href="https://github.com/curl/perf">curl/perf on GitHub</a>
</div>

<a href=\"index.html\">index</a> &middot; <a href=\"compare.html\">protocol comparisons</a> &middot; <a href=\"history.html\">history</a> &middot <a href="overview.html">overview</a>

<p>

<details><summary>$numlogs builds</summary>
<table>
<tr><td>First</td><td>$firststamp (local time)</td></tr>
<tr><td>Last</td><td>$done (local time)</td></tr>
<tr><td>Period</td><td>$buildperiod days</td></tr>
<tr><td>Rendered</td><td>$now</td></tr>
</table>
</details>

HEAD
        ;
    if(@curlv_changes) {
        my $n = scalar(@curlv_changes);
        my $label = $n == 1 ? "1 curl -V output" : "$n curl -V outputs";
        push @o, "<details><summary>$label</summary>\n";
        push @o, $curlv_html;
        push @o, "</details>\n";
    }
    return @o;
}

print head();

builddetails($numrounds);

my %groupnames;
for my $g (values %groups) {
    my @a = split(/,/, $g);
    for my $e (@a) {
        $groupnames{$e}++;
    }
}

for my $g (keys %groupnames) {
    open(G, ">$outdir/$g.html");
    print G head();
    close(G);
}

my @output;
my @deltas;

push @output, show("Download speed single transfer HTTP://",
                   "higher",
                   "100G-speed",
                   "bytes/sec", %h1serial);
push @output, show("Allocations for a single HTTP transfer",
                   "lower",
                   "single-numallocs",
                   "allocs", %allocations);
push @output, show("Allocated memory for a single HTTP transfer",
                   "lower",
                   "single-maxalloc",
                   "bytes", %maxalloc);

push @output, show("Download speed parallel HTTP/1",
                   "higher",
                   "h1-parallel-speed",
                   "bytes/sec", %h1p);
push @output, show("Download speed parallel HTTP/2",
                   "higher",
                   "h2-parallel-speed",
                   "bytes/sec", %h2p);
push @output, show("Download speed parallel HTTP/3",
                   "higher",
                   "h3-parallel-speed",
                   "bytes/sec", %h3p);
push @output, show("Download speed parallel FTPS",
                   "higher",
                   "ftps-parallel-speed",
                   "bytes/sec", %ftpsp);

push @output, show("Memory use for parallel HTTP/1",
                   "lower",
                   "h1-parallel-mem",
                   "bytes", %h1pbytes);
push @output, show("Memory use for parallel HTTP/2",
                   "lower",
                   "h2-parallel-mem",
                   "bytes", %h2pbytes);
push @output, show("Memory use for parallel HTTP/3",
                   "lower",
                   "h3-parallel-mem",
                   "bytes", %h3pbytes);
push @output, show("Memory use for parallel FTPS",
                   "lower",
                   "ftps-parallel-mem",
                   "bytes", %ftpspbytes);

push @output, show("CPU use for parallel HTTP/1",
                   "lower",
                   "h1-parallel-cpu",
                   "CPU%", %h1pcpu);
push @output, show("CPU use for parallel HTTP/2",
                   "lower",
                   "h2-parallel-cpu",
                   "CPU%", %h2pcpu);
push @output, show("CPU use for parallel HTTP/3",
                   "lower",
                   "h3-parallel-cpu",
                   "CPU%", %h3pcpu);
push @output, show("CPU use for parallel FTPS",
                   "lower",
                   "ftps-parallel-cpu",
                   "CPU%", %ftpspcpu);

push @output, show("Upload speed parallel HTTP/1",
                   "higher",
                   "h1-parallel-upload-speed",
                   "bytes/sec", %h1pu);
push @output, show("Upload speed parallel HTTP/2",
                   "higher",
                   "h2-parallel-upload-speed",
                   "bytes/sec", %h2pu);
push @output, show("Upload speed parallel HTTP/3",
                   "higher",
                   "h3-parallel-upload-speed",
                   "bytes/sec", %h3pu);

push @output, show("Memory use for parallel upload HTTP/1",
                   "lower",
                   "h1-parallel-upload-mem",
                   "bytes", %h1pubytes);
push @output, show("Memory use for parallel upload HTTP/2",
                   "lower",
                   "h2-parallel-upload-mem",
                   "bytes", %h2pubytes);
push @output, show("Memory use for parallel upload HTTP/3",
                   "lower",
                   "h3-parallel-upload-mem",
                   "bytes", %h3pubytes);

push @output, show("CPU use for parallel upload HTTP/1",
                   "lower",
                   "h1-parallel-upload-cpu",
                   "CPU%", %h1pucpu);
push @output, show("CPU use for parallel upload HTTP/2",
                   "lower",
                   "h2-parallel-upload-cpu",
                   "CPU%", %h2pucpu);
push @output, show("CPU use for parallel upload HTTP/3",
                   "lower",
                   "h3-parallel-upload-cpu",
                   "CPU%", %h3pucpu);

push @output, show("HTTP/1 parallel requests",
                   "higher",
                   "h1-requests",
                   "requests/sec", %h1r);
push @output, show("HTTP/2 parallel requests",
                   "higher",
                   "h2-requests",
                   "requests/sec", %h2r);
push @output, show("HTTP/3 parallel requests",
                   "higher",
                   "h3-requests",
                   "requests/sec", %h3r);

push @output, show("Memory use for HTTP/1 parallel requests",
                   "lower",
                   "h1-req-mem",
                   "bytes", %h1rbytes);
push @output, show("Memory use for HTTP/2 parallel requests",
                   "lower",
                   "h2-req-mem",
                   "bytes", %h2rbytes);
push @output, show("Memory use for HTTP/3 parallel requests",
                   "lower",
                   "h3-req-mem",
                   "bytes", %h3rbytes);

push @output, show("CPU use for HTTP/1 parallel requests",
                   "lower",
                   "h1-req-cpu",
                   "CPU%", %h1rcpu);
push @output, show("CPU use for HTTP/2 parallel requests",
                   "lower",
                   "h2-req-cpu",
                   "CPU%", %h2rcpu);
push @output, show("CPU use for HTTP/3 parallel requests",
                   "lower",
                   "h3-req-cpu",
                   "CPU%", %h3rcpu);

push @output, show("Curl_easy struct size",
                   "lower",
                   "easy-handle",
                   "bytes", %curleasy) if %curleasy;
push @output, show("Curl_multi struct size",
                   "lower",
                   "multi-handle",
                   "bytes", %curlmulti) if %curlmulti;
push @output, show("connectdata struct size",
                   "lower",
                   "connectdata",
                   "bytes", %connectdata) if %connectdata;
push @output, show("Limit-rate CPU use",
                   "lower",
                   "h1rate-cpu",
                   "CPU%", %h1limitcpu) if %h1limitcpu;
push @output, show("Limit-rate network speed",
                   "exact",
                   "h1rate-speed",
                   "bytes/sec", %h1limitrate) if %h1limitrate;
push @output, show("base64 encoding",
                   "lower",
                   "b64enc",
                   "nanoseconds", %b64enc) if %b64enc;
push @output, show("base64 decoding",
                   "lower",
                   "b64dec",
                   "nanoseconds", %b64dec) if %b64dec;
push @output, show("snprintf",
                   "lower",
                   "snprintf",
                   "nanoseconds", %snprintf) if %snprintf;
push @output, show("maprintf",
                   "lower",
                   "maprintf",
                   "nanoseconds", %maprintf) if %maprintf;
push @output, show("simple printf",
                   "lower",
                   "simplef",
                   "nanoseconds", %simplef) if %simplef;
push @output, show("URL parsing",
                   "lower",
                   "urlparser",
                   "nanoseconds", %urlparser) if %urlparser;
push @output, show("URL encode",
                   "lower",
                   "urlencode",
                   "nanoseconds", %urlenc) if %urlenc;
push @output, show("URL decode",
                   "lower",
                   "urldecode",
                   "nanoseconds", %urldec) if %urldec;
push @output, show("date parsing",
                   "lower",
                   "dateparser",
                   "nanoseconds", %dateparser) if %dateparser;
push @output, show("number parsing",
                   "lower",
                   "numparser",
                   "nanoseconds", %numparser) if %numparser;
push @output, show("autotools build time",
                   "lower",
                   "build",
                   "seconds", %buildtime) if %buildtime;
push @output, show("HTTP/1 response header parsing",
                   "lower",
                   "respheaders",
                   "nanoseconds", %respheaders) if %respheaders;
push @output, show("WebSocket receive 125 byte frames",
                   "lower",
                   "wsrecv125",
                   "nanoseconds", %wsrecv125) if %wsrecv125;
push @output, show("WebSocket send 125 byte frames",
                   "lower",
                   "wssend125",
                   "nanoseconds", %wssend125) if %wssend125;
push @output, show("WebSocket receive 1024 byte frames",
                   "lower",
                   "wsrecv1024",
                   "nanoseconds", %wsrecv1024) if %wsrecv1024;
push @output, show("WebSocket send 1024 byte frames",
                   "lower",
                   "wssend1024",
                   "nanoseconds", %wssend1024) if %wssend1024;

push @output, show("Transfer speed single WebSocket upload",
                   "higher",
                   "wsupload",
                   "bytes/sec", %wsuspeed) if (%wsuspeed);
push @output, show("Memory use single WebSocket upload",
                   "lower",
                   "wsumem",
                   "bytes", %wsumem) if (%wsumem);
push @output, show("CPU use single WebSocket upload",
                   "lower",
                   "wsucpu",
                   "CPU%", %wsucpu) if (%wsucpu);

push @output, show("Cookie receive speed",
                   "lower",
                   "cookierecv",
                   "nanoseconds", %cookierecv) if %cookierecv;

push @output, show("curl tool binary size",
                   "lower",
                   "curlsize",
                   "bytes", %curlsize) if (%curlsize);

push @output, show("libcurl.a binary size",
                   "lower",
                   "libcurlsize",
                   "bytes", %libcurlsize) if (%libcurlsize);

push @output, show("curl_easy_option_by_name",
                   "lower",
                   "optbyname",
                   "nanoseconds", %optbyname) if %optbyname;
push @output, show("curl_easy_option_by_id",
                   "lower",
                   "optbyid",
                   "nanoseconds", %optbyid) if %optbyid;
push @output, show("MIME base64 encoding",
                   "lower",
                   "mimeenc-base64",
                   "microseconds", %mimeenc_base64) if %mimeenc_base64;
push @output, show("MIME quoted-printable text encoding",
                   "lower",
                   "mimeenc-qp-text",
                   "microseconds", %mimeenc_qptext) if %mimeenc_qptext;
push @output, show("MIME quoted-printable binary encoding",
                   "lower",
                   "mimeenc-qp-bin",
                   "microseconds", %mimeenc_qpbin) if %mimeenc_qpbin;

printf "<details><summary>%u data-points</summary>\n", scalar(%alltests);

for my $t (sort keys %alltests) {
    print "<a href=\"$t.html\">$t</a>, ";
}
print "</details>\n";

printf "<details><summary>data groups</summary>\n";

for my $g (sort keys %groupnames) {
    print "<a href=\"$g.html\">$g</a>, ";
}

print "</details>\n";

# show deltas moving average vs std dev

my @d;
for my $t (sort keys %mdeltas) {
    my ($mav, $std) = split(/;/, $mdeltas{$t});
    if(abs($mav) > $std * 2) {
        push @d, sprintf "<tr><td>".
            "<b>%.2f%%</b>".
            "</td><td>".
            "<a href=\"%s.html\">%s</a> delta is larger than double std dev (%.2f%%)".
            "</td></tr>\n",
            $mav, $t, $alltests{$t}, $std;
    }
}
if(@d) {
    printf "<details open><summary>%u moving averages to watch</summary>\n",
        scalar(@d);
    print "<table>\n";
    print @d;
    print "</table>\n";
    print "</details>\n";
}

print @output;

print "<h3> configure</h3>";
print @confopts;
print "<h3> curl -V</h3>\n";
if($curlv_html ne "") {
    print $curlv_html;
}
else {
    for my $c (@curlv) {
        print html_escape($c) . "<br>\n";
    }
}

open(O, ">out/history.html");
print O head();
print O @history;
close(O);

open(O, ">out/overview.html");
print O <<HEAD
<style>
  img {
      max-width: 12%;
  }
</style>
HEAD
    ;
print O head();

for my $t (@testorder) {
    print O "<a href=\"$t.html\"><img src=\"0-$t-$id.svg\"></a>\n";
}
close(O);

open(O, ">$outdir/compare.html");
print O head();
print O compare($id);
close(O);

# create a dedicated HTML page for each test
for my $i (0 .. $#testorder) {
    my $t = $testorder[$i];
    my $prev = $i > 0 ? $testorder[$i - 1] : undef;
    my $next = $i < $#testorder ? $testorder[$i + 1] : undef;

    open(T, ">$outdir/$t.html");
    print T head();
    print T @{$testpage{$t}};
    if(defined $prev || defined $next) {
        print T "<hr>\n";
        print T "<div style=\"display: flex; justify-content: space-between; gap: 1em;\">\n";
        if(defined $prev) {
            print T "<span><a href=\"$prev.html\">&larr; Previous: $alltests{$prev} ($prev)</a></span>\n";
        }
        else {
            print T "<span></span>\n";
        }
        if(defined $next) {
            print T "<span><a href=\"$next.html\">Next: $alltests{$next} ($next) &rarr;</a></span>\n";
        }
        else {
            print T "<span></span>\n";
        }
        print T "</div>\n";
    }
    close(T);
}
