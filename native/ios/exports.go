package main

/*
#include <stdlib.h>
*/
import "C"
import (
	"encoding/json"
	"sync"
	"unsafe"
)

// Swift owns one runtime per scene. A generation handle keeps late events from a closed match isolated.
type runtime struct {
	match  *match
	events chan []byte
}

var registry = struct {
	sync.Mutex
	next int
	runs map[int]*runtime
}{runs: map[int]*runtime{}}

func current(handle C.int) *runtime {
	registry.Lock()
	defer registry.Unlock()
	return registry.runs[int(handle)]
}

//export GameOpen
func GameOpen(assets, state *C.char) C.int {
	run := &runtime{events: make(chan []byte, 256)}
	m, url, err := newMatch(C.GoString(assets), C.GoString(state), func(kind string, value any) {
		packet, _ := json.Marshal(map[string]any{"kind": kind, "value": value})
		select {
		case run.events <- packet:
		case <-run.match.ctx.Done():
		default:
			// Stop an overloaded match instead of blocking the UI or growing a queue.
			run.match.cancel()
		}
	})
	if err != nil {
		return 0
	}
	run.match = m
	packet, _ := json.Marshal(map[string]string{"kind": "engine", "value": url})
	run.events <- packet
	registry.Lock()
	defer registry.Unlock()
	registry.next++
	registry.runs[registry.next] = run
	return C.int(registry.next)
}

//export GameNext
func GameNext(handle C.int) *C.char {
	run := current(handle)
	if run == nil {
		return nil
	}
	var batch []json.RawMessage
	select {
	case <-run.match.ctx.Done():
		return nil
	case packet := <-run.events:
		batch = append(batch, packet)
	}
	for len(batch) < 32 && len(run.events) > 0 {
		batch = append(batch, <-run.events)
	}
	data, _ := json.Marshal(batch)
	return C.CString(string(data))
}

//export GameFree
func GameFree(p *C.char) { C.free(unsafe.Pointer(p)) }

//export GameHost
func GameHost(handle C.int, provider *C.char) {
	choice := C.GoString(provider)
	if run := current(handle); run != nil && (choice == "cloudflare" || choice == "tunnl") {
		run.match.host(choice)
	}
}

//export GameFrame
func GameFrame(handle C.int, id, data *C.char) {
	if run := current(handle); run != nil {
		run.match.send(C.GoString(id), json.RawMessage(C.GoString(data)))
	}
}

//export GameClose
func GameClose(handle C.int) {
	registry.Lock()
	run := registry.runs[int(handle)]
	delete(registry.runs, int(handle))
	registry.Unlock()
	if run != nil {
		run.match.close()
	}
}
func main() {}
