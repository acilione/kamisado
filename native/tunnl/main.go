package main

import (
	"context"
	"flag"
	"fmt"
	"kamisado/tunnl/relay"
	"os"
	"os/signal"
)

func main() {
	port := flag.Int("port", 0, "Local game port")
	directory := flag.String("state", "", "Private app state directory")
	flag.Parse()
	if *port < 1 || *port > 65535 || *directory == "" {
		fmt.Println("ERROR Invalid connector configuration.")
		os.Exit(1)
	}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt)
	defer cancel()
	err := relay.Run(ctx, *port, *directory, func(event, address string) {
		if event == "ready" {
			fmt.Println("READY " + address)
		} else {
			fmt.Println("RECONNECTING")
		}
	})
	if ctx.Err() == nil && err != nil {
		fmt.Println("ERROR " + err.Error())
		os.Exit(1)
	}
}
