# Network setup and packet capture for check-s3.sh.
minio=$(docker compose ps -q minio)
clickhouse=$(docker compose ps -q clickhouse)
minio_pid=$(docker inspect -f '{{.State.Pid}}' "$minio")
ch_pid=$(docker inspect -f '{{.State.Pid}}' "$clickhouse")
minio_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$minio")
sudo nsenter -t "$minio_pid" -n tc qdisc replace dev eth0 root netem delay 25ms
printf "%s\n" "$(sudo nsenter -t "$minio_pid" -n tc qdisc show dev eth0)" > "$out/netem.txt"
grep -q 'delay 25ms' "$out/netem.txt"


capture() {
  local phase=$1 pid status=0
  coproc TRACE { sudo timeout --signal=INT --kill-after=2s 5s nsenter -t "$ch_pid" -n \
    tcpdump -i eth0 -nn -s 0 -U -Z root -w "$out/$phase.pcap" "host $minio_ip and tcp port 9000" 2>&1; }
  pid=$TRACE_PID
  while IFS= read -r -t 5 banner; do
    printf '%s\n' "$banner" >> "$out/$phase-tcpdump.log"
    if [[ "$banner" == *"listening on"* ]]; then break; fi
  done <&"${TRACE[0]}"
  grep -q 'listening on' "$out/$phase-tcpdump.log"
  shift
  "$@"
  wait "$pid" || status=$?
  [[ "$status" == 0 || "$status" == 124 ]]
  sudo chown "$(id -u):$(id -g)" "$out/$phase.pcap"
  tshark -r - -d tcp.port==9000,http -Y 'http.request or http.response' -T fields -E header=y -E occurrence=f \
    -e frame.number -e frame.time_epoch -e http.request.method -e http.request.uri -e http.range \
    -e http.response.code -e http.content_length -e http.time -e http.request_in \
    < "$out/$phase.pcap" > "$out/$phase-http.tsv"
}
