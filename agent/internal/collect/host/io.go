package host

import (
	"io/fs"
	"math"
	"math/bits"
	"strconv"
	"strings"
	"syscall"

	"github.com/oapi-codegen/nullable"

	"github.com/AZAZ3LL0/samat-ssh/agent/internal/api/gen"
)

func loadAverage(proc fs.FS) nullable.Nullable[gen.HostLoad] {
	data, err := fs.ReadFile(proc, "loadavg")
	fields := strings.Fields(string(data))
	var values [3]float64
	if err != nil || len(fields) < len(values) {
		return nullable.NewNullNullable[gen.HostLoad]()
	}
	for i := range values {
		n, err := strconv.ParseFloat(fields[i], 64)
		if err != nil || n < 0 || math.IsNaN(n) || math.IsInf(n, 0) {
			return nullable.NewNullNullable[gen.HostLoad]()
		}
		values[i] = n
	}
	return nullable.NewNullableWithValue(gen.HostLoad{M1: values[0], M5: values[1], M15: values[2]})
}

func uptime(proc fs.FS) nullable.Nullable[int64] {
	data, err := fs.ReadFile(proc, "uptime")
	fields := strings.Fields(string(data))
	if err == nil && len(fields) > 0 {
		seconds, err := strconv.ParseFloat(fields[0], 64)
		if err == nil && seconds >= 0 && seconds < math.MaxInt64 {
			return nullable.NewNullableWithValue(int64(seconds))
		}
	}
	return nullable.NewNullNullable[int64]()
}

type counters struct{ in, out uint64 }

func rate(now, before uint64, measured bool, elapsed, bytesPerUnit float64) nullable.Nullable[float64] {
	if !measured || elapsed <= 0 || now < before {
		return nullable.NewNullNullable[float64]()
	}
	return nullable.NewNullableWithValue(float64(now-before) * bytesPerUnit / elapsed)
}

func readCounters(in, out string) (counters, bool) {
	a, ea := strconv.ParseUint(in, 10, 64)
	b, eb := strconv.ParseUint(out, 10, 64)
	return counters{a, b}, ea == nil && eb == nil
}

func network(proc fs.FS, prev map[string]counters, elapsed float64) (nullable.Nullable[[]gen.HostInterface], map[string]counters) {
	data, err := fs.ReadFile(proc, "net/dev")
	if err != nil {
		return nullable.NewNullNullable[[]gen.HostInterface](), nil
	}
	current := make(map[string]counters)
	rows := []gen.HostInterface{}
	for line := range strings.SplitSeq(string(data), "\n") {
		delimiter := strings.LastIndexByte(line, ':')
		if delimiter < 0 {
			continue
		}
		name := strings.TrimSpace(line[:delimiter])
		fields := strings.Fields(line[delimiter+1:])
		row := gen.HostInterface{
			Name:  name,
			RxBps: nullable.NewNullNullable[float64](),
			TxBps: nullable.NewNullNullable[float64](),
		}
		if len(fields) >= 9 {
			if sample, ok := readCounters(fields[0], fields[8]); ok {
				before, seen := prev[name]
				row.RxBps = rate(sample.in, before.in, seen, elapsed, 1)
				row.TxBps = rate(sample.out, before.out, seen, elapsed, 1)
				current[name] = sample
			}
		}
		rows = append(rows, row)
	}
	return nullable.NewNullableWithValue(rows), current
}

func diskCounters(proc fs.FS) map[string]counters {
	data, err := fs.ReadFile(proc, "diskstats")
	if err != nil {
		return nil
	}
	current := make(map[string]counters)
	for line := range strings.SplitSeq(string(data), "\n") {
		f := strings.Fields(line)
		if len(f) < 10 {
			continue
		}
		if sample, ok := readCounters(f[5], f[9]); ok {
			current[f[0]+":"+f[1]] = sample
		}
	}
	return current
}

func disks(proc fs.FS, prev map[string]counters, elapsed float64) (nullable.Nullable[[]gen.HostDisk], map[string]counters) {
	mounts, err := fs.ReadFile(proc, "self/mountinfo")
	if err != nil {
		return nullable.NewNullNullable[[]gen.HostDisk](), nil
	}
	current := diskCounters(proc)
	rows := []gen.HostDisk{}
	unescape := strings.NewReplacer(`\040`, " ", `\011`, "\t", `\012`, "\n", `\134`, `\`)
	for line := range strings.SplitSeq(string(mounts), "\n") {
		mount, source, ok := strings.Cut(line, " - ")
		fields, fsInfo := strings.Fields(mount), strings.Fields(source)
		if !ok || len(fields) < 5 || len(fsInfo) < 2 {
			continue
		}
		// Overlay and ZFS also expose local capacity without a single block device.
		deviceSource := strings.HasPrefix(fsInfo[1], "/dev/")
		sample, blockDevice := current[fields[2]]
		if !deviceSource && !blockDevice && fsInfo[0] != "zfs" && fsInfo[0] != "overlay" {
			continue
		}
		row := gen.HostDisk{
			MountPoint: unescape.Replace(fields[4]),
			Device:     nullable.NewNullNullable[string](),
			ReadBps:    nullable.NewNullNullable[float64](),
			WriteBps:   nullable.NewNullNullable[float64](),
		}
		if deviceSource {
			row.Device = nullable.NewNullableWithValue(unescape.Replace(fsInfo[1]))
		}
		row.TotalBytes, row.UsedBytes = capacity(row.MountPoint)
		if blockDevice {
			before, seen := prev[fields[2]]
			// Linux diskstats counts sectors of 512 bytes regardless of physical sector size.
			row.ReadBps = rate(sample.in, before.in, seen, elapsed, 512)
			row.WriteBps = rate(sample.out, before.out, seen, elapsed, 512)
		}
		rows = append(rows, row)
	}
	return nullable.NewNullableWithValue(rows), current
}

func capacity(path string) (nullable.Nullable[int64], nullable.Nullable[int64]) {
	var stat syscall.Statfs_t
	if err := syscall.Statfs(path, &stat); err != nil || stat.Bsize <= 0 || stat.Bfree > stat.Blocks {
		return nullable.NewNullNullable[int64](), nullable.NewNullNullable[int64]()
	}
	blockSize := uint64(stat.Bsize)
	return blockBytes(stat.Blocks, blockSize), blockBytes(stat.Blocks-stat.Bfree, blockSize)
}

func blockBytes(blocks, size uint64) nullable.Nullable[int64] {
	high, low := bits.Mul64(blocks, size)
	if high != 0 || low > math.MaxInt64 {
		return nullable.NewNullNullable[int64]()
	}
	return nullable.NewNullableWithValue(int64(low))
}
