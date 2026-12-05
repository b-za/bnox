// bnox-nats-probe: the publish probes of bnox-validate (bnox D008, bnox-bg
// D637). One connection per identity; each probe is published and flushed,
// and the broker's permission violation (or its absence) decides the result.
//
//	bnox-nats-probe <checks.json> <seed-dir>
//
// checks.json: {"<identity>": [{"subject": "...", "expect": "accept"|"reject"}, ...], ...}
// Also checks that an anonymous connection cannot publish.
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
	var checks map[string][]check
	if err := json.Unmarshal(raw, &checks); err != nil {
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
		refused, err := probe([]nats.Option{opt}, subjects)
		if err != nil {
			fmt.Printf("FAIL: %s: %v\n", id, err)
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
				fmt.Printf("FAIL: %s publish %s: expected %s, got %s\n", id, c.Subject, c.Expect, got)
			}
		}
	}
	fmt.Printf("bnox-validate: %d passed, %d failed (%d identities)\n", pass, fail, len(ids))
	if fail != 0 {
		os.Exit(1)
	}
}
