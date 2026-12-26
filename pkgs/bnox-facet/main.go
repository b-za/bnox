package main

import (
	"flag"
	"fmt"
	"os"
	"strings"
)

const usage = `usage:
  bnox-facet shape -plan <plan.json> -install <name> -facet <name> -file <facet.json>
      the file's shape against its hosting thing's JSON Schema, and its
      references to the thing itself (at a rebuild: bnox's build runs it)
  bnox-facet check -plan <plan.json> -dir <folder> [-changed <key>,...]
      every facet in <folder> (files named by their contracts-bucket keys):
      shape, self references, and references to other things per org.
      With -changed, only the problems those keys cause, in themselves or
      in the facets that depend on them (at a deploy).
exit: 0 every check passed, 1 a check failed, 2 bnox-facet could not run`

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}
	switch os.Args[1] {
	case "shape":
		os.Exit(runShape(os.Args[2:]))
	case "check":
		os.Exit(runCheck(os.Args[2:]))
	default:
		fmt.Fprintln(os.Stderr, usage)
		os.Exit(2)
	}
}

func fatal(err error) int {
	fmt.Fprintln(os.Stderr, "bnox-facet:", err)
	return 2
}

func runShape(args []string) int {
	fs := flag.NewFlagSet("shape", flag.ContinueOnError)
	planPath := fs.String("plan", "", "")
	install := fs.String("install", "", "")
	facet := fs.String("facet", "", "")
	file := fs.String("file", "", "")
	if err := fs.Parse(args); err != nil || *planPath == "" || *install == "" || *facet == "" || *file == "" {
		fmt.Fprintln(os.Stderr, usage)
		return 2
	}
	p, err := readPlan(*planPath)
	if err != nil {
		return fatal(err)
	}
	pf, ok := p.Facets[*facet]
	if !ok {
		return fatal(fmt.Errorf("no thing on this host hosts facet %s", *facet))
	}
	in, ok := p.Installs[*install]
	if !ok {
		return fatal(fmt.Errorf("no install %s in the plan", *install))
	}
	d, err := readDescription(pf.Description)
	if err != nil {
		return fatal(err)
	}
	b, err := os.ReadFile(*file)
	if err != nil {
		return fatal(err)
	}
	var problems []string
	doc, err := decodeJSON(b)
	if err != nil {
		problems = append(problems, "not valid JSON: "+err.Error())
	} else {
		if err := shape(pf.Schema, doc); err != nil {
			problems = append(problems, err.Error())
		}
		problems = append(problems, selfErrors(d, doc, in.Self)...)
	}
	for _, m := range problems {
		fmt.Printf("bnox-facet: %s's %s facet: %s\n", *install, *facet, m)
	}
	if len(problems) > 0 {
		return 1
	}
	fmt.Printf("bnox-facet: %s's %s facet: shape and self references pass\n", *install, *facet)
	return 0
}

func runCheck(args []string) int {
	fs := flag.NewFlagSet("check", flag.ContinueOnError)
	planPath := fs.String("plan", "", "")
	dir := fs.String("dir", "", "")
	changed := fs.String("changed", "", "")
	if err := fs.Parse(args); err != nil || *planPath == "" || *dir == "" {
		fmt.Fprintln(os.Stderr, usage)
		return 2
	}
	p, err := readPlan(*planPath)
	if err != nil {
		return fatal(err)
	}
	s, err := LoadSet(p, *dir)
	if err != nil {
		return fatal(err)
	}
	for _, n := range s.Notices {
		fmt.Println("bnox-facet: notice:", n)
	}
	ps := s.Check()
	if *changed != "" {
		ps = Touching(ps, strings.Split(*changed, ","))
	}
	for _, pr := range ps {
		fmt.Println("bnox-facet:", pr)
	}
	if len(ps) > 0 {
		return 1
	}
	fmt.Printf("bnox-facet: %d facet file(s) checked; all pass\n", len(s.entries))
	return 0
}
