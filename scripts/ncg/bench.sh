#!/bin/bash
# usage: bench.sh <smp-server> <rounds> <messages> <variant>... ; each variant's CLI at bin/<variant>/simplex-chat
set -eu
P=$PWD/bench
SMP=$1 rounds=$2 count=$3
shift 3
PACE=${PACE:-0.15}
mkdir -p $P/smp/bin $P/results
cp "$SMP" $P/smp/bin/smp-server
chmod +x $P/smp/bin/smp-server
export SMP_SERVER_CFG_PATH=$P/smp/cfg
export SMP_SERVER_LOG_PATH=$P/smp/log
$P/smp/bin/smp-server -v
$P/smp/bin/smp-server init -y --ip 127.0.0.1 --no-password --disable-web --accept-reports off
sed -i 's/^port = 5223,443$/port = 5223/' $P/smp/cfg/smp-server.ini
grep -n '^port = 5223$' $P/smp/cfg/smp-server.ini
SRV="smp://$(cat $P/smp/cfg/fingerprint)@localhost:5223"
echo "server $SRV"
printf 'set -g history-limit 50000\nset -g remain-on-exit on\n' > $P/tmux.conf
T="tmux -L ncgbench -f $P/tmux.conf"
S="tmux -L ncgsrv"

server_start() {
  $S kill-server 2> /dev/null || true
  sleep 1
  $S new-session -d -s smp "$P/smp/bin/smp-server start > $P/smp/server.log 2>&1"
  for i in $(seq 1 60); do
    if ss -ltn | grep -q ':5223 '; then return 0; fi
    sleep 0.5
  done
  echo "server did not start" >&2
  cat $P/smp/server.log >&2
  return 1
}

start() {
  local n=$1 rts=$2
  mkdir -p $RUN/$n
  rm -f $RUN/$n/exit.txt
  $T new-session -d -s $n -x 300 -y 60 -c $RUN/$n \
    "$BIN -d $n -s '$SRV' --user-display-name $n +RTS $rts -RTS 2> $RUN/$n/stderr.txt; echo \$? > $RUN/$n/exit.txt"
}

pane() {
  $T capture-pane -p -J -t $1 -S -10000
}

waitfor() {
  local n=$1 pat=$2 i
  for i in $(seq 1 120); do
    if pane $n | grep -q -- "$pat"; then return 0; fi
    sleep 0.5
  done
  echo "timeout waiting for '$pat' in $n" >&2
  pane $n | tail -20 >&2
  return 1
}

typecmd() {
  $T send-keys -t $1 -l "$2"
  $T send-keys -t $1 Enter
}

quit() {
  local n=$1 i
  typecmd $n "/q"
  for i in $(seq 1 120); do
    if [ -f $RUN/$n/exit.txt ]; then return 0; fi
    sleep 0.5
  done
  echo "$n did not exit" >&2
  return 1
}

rcvcount() {
  pane bob | grep -c 'alice> m[0-9]' || true
}

received() {
  pane bob | grep -q "alice> m$(printf %03d $1)\$"
}

ticks() {
  awk '{print $14 + $15}' /proc/$1/stat
}

server_start
BIN=$PWD/bin/$1/simplex-chat
RUN=$P/pristine
start bob ""
start alice ""
waitfor bob 'Type /help'
waitfor alice 'Type /help'
sleep 3
typecmd bob "/c"
waitfor bob 'invitation link'
sleep 1
link=$(pane bob | grep -o -E '(https://|simplex:/)[^ ]+' | tail -1)
typecmd alice "/c $link"
waitfor alice 'bob: contact is connected'
waitfor bob 'alice: contact is connected'
sleep 3
quit alice
quit bob
$T kill-server 2> /dev/null || true
$S kill-server 2> /dev/null || true
sleep 1
cp -a $P/smp/log $P/smp-pristine-log

for r in $(seq 1 $rounds); do
  for v in "$@"; do
    BIN=$PWD/bin/$v/simplex-chat
    RUN=$P/run-$v-$r
    out=$P/results/$v-$r
    rm -rf $RUN $out
    cp -a $P/pristine $RUN
    mkdir -p $out
    rm -rf $P/smp/log
    cp -a $P/smp-pristine-log $P/smp/log
    server_start
    start bob "-s$out/rcv-stats.txt"
    start alice "-s$out/snd-stats.txt"
    waitfor bob 'subscribed' || true
    waitfor alice 'subscribed' || true
    sleep 3
    bpid=$(pgrep -f "^$BIN -d bob " | head -1)
    apid=$(pgrep -f "^$BIN -d alice " | head -1)
    t0=$(ticks $bpid)
    s0=$(ticks $apid)
    for i in $(seq 1 $count); do
      typecmd alice "@bob m$(printf %03d $i)"
      sleep $PACE
    done
    last=-1 same=0
    for i in $(seq 1 600); do
      received $count && break
      c=$(rcvcount)
      if [ "$c" = "$last" ]; then same=$((same + 1)); else same=0 last=$c; fi
      [ $same -ge 20 ] && break
      sleep 0.5
    done
    got=$(rcvcount)
    sleep 5
    t1=$(ticks $bpid)
    s1=$(ticks $apid)
    quit alice
    quit bob
    $T kill-server 2> /dev/null || true
    $S kill-server 2> /dev/null || true
    rcvalloc=$(grep 'allocated in the heap' $out/rcv-stats.txt | awk '{print $1}' | tr -d ,)
    sndalloc=$(grep 'allocated in the heap' $out/snd-stats.txt | awk '{print $1}' | tr -d ,)
    echo "round $r variant $v received $got of $count receiver_ticks $((t1 - t0)) sender_ticks $((s1 - s0)) receiver_alloc $rcvalloc sender_alloc $sndalloc load $(cut -d' ' -f1 /proc/loadavg)" | tee -a $P/results/summary.txt
  done
done
