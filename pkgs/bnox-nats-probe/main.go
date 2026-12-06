// bnox-nats-probe: the publish probes of bnox-validate (bnox D008, bnox-bg
// D637). One connection per identity; each probe is published and flushed,
// and the broker's permission violation (or its absence) decides the result.
//
//	bnox-nats-probe <checks.json> <seed-dir>
//
// checks.json (v0.6.0):
//
//	{"publish":   {"<identity>": [{"subject": "...", "expect": "accept"|"reject"}, ...]},
//	 "subscribe": {"<identity>": [{"subject": "...", "expect": "accept"|"reject"}, ...]},
//	 "responses": [{"responder": "...", "requester": "...", "subject": "...", "replies": N}]}
//
// Subscribing stores nothing, so every identity's subscriptions are probed
// too (watch offers included, bnox D027). A responses check has the
// responder answer one request N times and the requester count the replies
// (bnox D029); requests are never stored. Also checks that an anonymous
// connection is refused.
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"sort"
	"strings"
	"time"

	"github.com/nats-io/nats.go"
)

type check struct {
	Subject string `json:"subject"`
	Expect  string `json:"expect"`
}

type responsesCheck struct {
	Responder string `json:"responder"`
	Requester string `json:"requester"`
	Subject   string `json:"subject"`
	Replies   int    `json:"replies"`
}

type allChecks struct {
	Publish   map[string][]check `json:"publish"`
	Subscribe map[string][]check `json:"subscribe"`
	Responses []responsesCheck   `json:"responses"`
}

func url() string {
	if u := os.Getenv("NATS_URL"); u != "" {
		return u
	}
	return "nats://127.0.0.1:4222"
}

// probe publishes each subject on one connection and reports which were refused.
func probe(opts []nats.Option, subjects []string) (map[string]bool, error) {
	errs := make(chan string, 64)
	opts = append(opts, nats.ErrorHandler(func(_ *nats.Conn, _ *nats.Subscription, err error) {
		if err != nil && strings.Contains(strings.ToLower(err.Error()), "permissions violation") {
			errs <- err.Error()
		}
	}), nats.Name("bnox-validate"), nats.NoReconnect())
	nc, err := nats.Connect(url(), opts...)
	if err != nil {
		return nil, err
	}
	defer nc.Close()
	refused := map[string]bool{}
	for _, s := range subjects {
		if err := nc.Publish(s, []byte("bnox-validate probe")); err != nil {
			return nil, err
		}
		if err := nc.FlushTimeout(5 * time.Second); err != nil {
			return nil, err
		}
		// the violation is sent before the PONG; give the async handler a moment
		select {
		case e := <-errs:
			if !strings.Contains(e, `"`+s+`"`) {
				return nil, fmt.Errorf("violation out of order: probe %q got %q", s, e)
			}
			refused[s] = true
		case <-time.After(150 * time.Millisecond):
		}
	}
	return refused, nil
}

// probeSubscribe subscribes to each subject on one connection and reports
// which subscriptions the broker refused.
func probeSubscribe(opts []nats.Option, subjects []string) (map[string]bool, error) {
	errs := make(chan string, 64)
	opts = append(opts, nats.ErrorHandler(func(_ *nats.Conn, _ *nats.Subscription, err error) {
		if err != nil && strings.Contains(strings.ToLower(err.Error()), "permissions violation") {
			errs <- err.Error()
		}
	}), nats.Name("bnox-validate"), nats.NoReconnect())
	nc, err := nats.Connect(url(), opts...)
	if err != nil {
		return nil, err
	}
	defer nc.Close()
	refused := map[string]bool{}
	for _, s := range subjects {
		sub, err := nc.SubscribeSync(s)
		if err != nil {
			return nil, err
		}
		if err := nc.FlushTimeout(5 * time.Second); err != nil {
			return nil, err
		}
		select {
		case e := <-errs:
			if !strings.Contains(e, `"`+s+`"`) {
				return nil, fmt.Errorf("violation out of order: subscription %q got %q", s, e)
			}
			refused[s] = true
		case <-time.After(150 * time.Millisecond):
		}
		_ = sub.Unsubscribe()
	}
	return refused, nil
}

// responses has the responder answer one request n times; it returns how
// many replies the requester received.
func responses(seedDir string, c responsesCheck) (int, error) {
	ropt, err := nats.NkeyOptionFromSeed(seedDir + "/" + c.Responder + ".seed")
	if err != nil {
		return 0, err
	}
	qopt, err := nats.NkeyOptionFromSeed(seedDir + "/" + c.Requester + ".seed")
	if err != nil {
		return 0, err
	}
	rc, err := nats.Connect(url(), ropt, nats.NoReconnect(), nats.Name("bnox-validate responder"))
	if err != nil {
		return 0, err
	}
	defer rc.Close()
	if _, err := rc.Subscribe(c.Subject, func(m *nats.Msg) {
		for i := 0; i < c.Replies; i++ {
			_ = m.Respond([]byte(fmt.Sprintf("%d", i)))
		}
	}); err != nil {
		return 0, err
	}
	if err := rc.FlushTimeout(5 * time.Second); err != nil {
		return 0, err
	}
	qc, err := nats.Connect(url(), qopt, nats.NoReconnect(), nats.Name("bnox-validate requester"),
		nats.CustomInboxPrefix(os.Getenv("BNOX_VALIDATE_ROOT")+".inbox."+c.Requester))
	if err != nil {
		return 0, err
	}
	defer qc.Close()
	inbox := qc.NewInbox()
	sub, err := qc.SubscribeSync(inbox)
	if err != nil {
		return 0, err
	}
	if err := qc.PublishRequest(c.Subject, inbox, []byte("bnox-validate")); err != nil {
		return 0, err
	}
	got := 0
	for {
		if _, err := sub.NextMsg(2 * time.Second); err != nil {
			break
		}
		got++
	}
	return got, nil
}

func main() {
	if len(os.Args) != 3 {
		fmt.Fprintln(os.Stderr, "usage: bnox-nats-probe <checks.json> <seed-dir>")
		os.Exit(2)
	}
	raw, err := os.ReadFile(os.Args[1])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	var all allChecks
	if err := json.Unmarshal(raw, &all); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	pass, fail := 0, 0

	fmt.Println("== anonymous connect must not publish")
	if nc, err := nats.Connect(url(), nats.NoReconnect()); err == nil {
		nc.Close()
		fmt.Println("FAIL: anonymous connection accepted")
		fail++
	} else {
		pass++
	}

	run := func(kind string, checks map[string][]check, probeFn func([]nats.Option, []string) (map[string]bool, error)) {
		ids := make([]string, 0, len(checks))
		for id := range checks {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		for _, id := range ids {
			cs := checks[id]
			subjects := make([]string, len(cs))
			for i, c := range cs {
				subjects[i] = c.Subject
			}
			opt, err := nats.NkeyOptionFromSeed(os.Args[2] + "/" + id + ".seed")
			if err != nil {
				fmt.Printf("FAIL: %s: seed: %v\n", id, err)
				fail += len(cs)
				continue
			}
			refused, err := probeFn([]nats.Option{opt}, subjects)
			if err != nil {
				fmt.Printf("FAIL: %s %s: %v\n", id, kind, err)
				fail += len(cs)
				continue
			}
			for _, c := range cs {
				got := "accept"
				if refused[c.Subject] {
					got = "reject"
				}
				if got == c.Expect {
					pass++
				} else {
					fail++
					fmt.Printf("FAIL: %s %s %s: expected %s, got %s\n", id, kind, c.Subject, c.Expect, got)
				}
			}
		}
	}
	run("publish", all.Publish, probe)
	run("subscribe", all.Subscribe, probeSubscribe)
	for _, c := range all.Responses {
		got, err := responses(os.Args[2], c)
		switch {
		case err != nil:
			fail++
			fmt.Printf("FAIL: %s answering %s on %s: %v\n", c.Responder, c.Requester, c.Subject, err)
		case got != c.Replies:
			fail++
			fmt.Printf("FAIL: %s answered %s %d times on %s; %d arrived\n", c.Responder, c.Requester, c.Replies, c.Subject, got)
		default:
			pass++
		}
	}
	fmt.Printf("bnox-validate broker: %d passed, %d failed (%d publish, %d subscribe identities, %d response checks)\n",
		pass, fail, len(all.Publish), len(all.Subscribe), len(all.Responses))
	if fail != 0 {
		os.Exit(1)
	}
}
