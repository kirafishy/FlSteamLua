package engine

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

func TestSenderCompletesBeforeReceiverSteamExit(t *testing.T) {
	sender, receiver, library, lua := newTransferPair(t)
	var steamActive atomic.Bool
	steamActive.Store(true)
	receiver.config.SkipSteamRunningCheck = false
	receiver.server.steamCheck = func() (bool, error) { return steamActive.Load(), nil }
	value := transferFixturePlan(t, sender, 8)
	id := startFixtureTransfer(t, sender, receiver, library, lua, value)
	awaitTransfer(t, receiver, id, func(s model.Session) bool { return s.Status == "waitingForSteamExit" })
	deadline := time.Now().Add(time.Second)
	for sender.sessionSnapshot(id).Status != "completed" {
		if time.Now().After(deadline) {
			t.Fatalf("receiver has all data but sender still waits for its installation: %+v", sender.sessionSnapshot(id))
		}
		time.Sleep(time.Millisecond)
	}
	awaitSessionDetached(t, sender, id)
	awaitSessionDetached(t, receiver, id)
	sender.Close()
	if _, err := os.Stat(filepath.Join(library, "steamapps", "appmanifest_777.acf")); !os.IsNotExist(err) {
		t.Fatal("receiver installed before Steam exited")
	}
	steamActive.Store(false)
	final := awaitTransfer(t, receiver, id, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	if final.Status != "completed" {
		t.Fatalf("receiver did not install independently after sender closed: %+v", final)
	}
	actual, err := os.ReadFile(filepath.Join(library, "steamapps", "common", "Fixture", "payload.bin"))
	if err != nil {
		t.Fatal(err)
	}
	want, err := os.ReadFile(value.Files[0].SourcePath)
	if err != nil || !bytes.Equal(actual, want) {
		t.Fatal("independent installation changed the received payload")
	}
}

func TestReceiverInstallFailureDoesNotChangeCompletedSend(t *testing.T) {
	sender, receiver, library, lua := newTransferPair(t)
	var steamActive atomic.Bool
	steamActive.Store(true)
	receiver.config.SkipSteamRunningCheck = false
	receiver.server.steamCheck = func() (bool, error) { return steamActive.Load(), nil }
	value := transferFixturePlan(t, sender, 8)
	id := startFixtureTransfer(t, sender, receiver, library, lua, value)
	awaitTransfer(t, receiver, id, func(s model.Session) bool { return s.Status == "waitingForSteamExit" })
	awaitTransfer(t, sender, id, func(s model.Session) bool { return s.Status == "completed" })
	awaitSessionDetached(t, receiver, id)
	sender.Close()
	target := filepath.Join(library, "steamapps", "common", "Fixture")
	if err := os.MkdirAll(filepath.Dir(target), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(target, []byte("directory conflict"), 0o600); err != nil {
		t.Fatal(err)
	}
	steamActive.Store(false)
	final := awaitTransfer(t, receiver, id, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
	if final.Status != "failed" || !strings.Contains(final.Error, "not a directory") {
		t.Fatalf("local installation failure was not reported by the receiver: %+v", final)
	}
	if sender.sessionSnapshot(id).Status != "completed" {
		t.Fatal("local installation failure changed the completed send")
	}
	if _, err := os.Stat(filepath.Join(library, "steamapps", "appmanifest_777.acf")); !os.IsNotExist(err) {
		t.Fatal("failed local installation published an app manifest")
	}
}

func TestSenderFailsWhenReceiverCannotAcceptAllData(t *testing.T) {
	for _, failure := range []string{"write failure", "file checksum failure"} {
		t.Run(failure, func(t *testing.T) {
			sender, receiver, library, lua := newTransferPair(t)
			value := transferFixturePlan(t, sender, 8)
			if failure == "file checksum failure" {
				value.Files[0].SHA256 = strings.Repeat("0", 64)
			}
			if _, err := sender.startSend(value.ID, "receiver", nil); err != nil {
				t.Fatal(err)
			}
			offer := waitForOffer(t, receiver)
			if failure == "write failure" {
				conflict := filepath.Join(library, "steamapps", ".flsteamlua", "incoming", offer.BundleID, "game", "payload.bin")
				if err := os.MkdirAll(conflict, 0o700); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := receiver.acceptOffer(offer.SessionID, library, lua, false); err != nil {
				t.Fatal(err)
			}
			final := awaitTransfer(t, sender, offer.SessionID, func(s model.Session) bool { return s.Status == "completed" || s.Status == "failed" })
			if final.Status != "failed" {
				t.Fatalf("sender accepted receiver data failure: %+v", final)
			}
			received := awaitTransfer(t, receiver, offer.SessionID, func(s model.Session) bool { return s.Status == "failed" || s.Status == "completed" })
			if received.Status != "failed" {
				t.Fatalf("receiver installed rejected data: %+v", received)
			}
			if _, err := os.Stat(filepath.Join(library, "steamapps", "appmanifest_777.acf")); !os.IsNotExist(err) {
				t.Fatal("receiver published an app manifest after rejecting data")
			}
		})
	}
}

func TestReceiverRejectsFinishBeforeAllChunksArrive(t *testing.T) {
	sender, receiver, library, lua := newTransferPair(t)
	value := transferFixturePlan(t, sender, 2)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	client, server, closeTransport := senderProgressTLSPair(t, ctx, sender, receiver)
	runtime := &sessionRuntime{data: model.Session{
		ID: "incomplete", Direction: "receive", Status: "transferring",
		TotalBytes: selectedBytes(value), TotalChunks: len(value.Chunks), TotalFiles: len(value.Files),
	}}
	r, err := receiver.prepareIncoming(runtime, &peerConn{conn: server}, model.OfferSummary{
		BundleID: value.ID, AppID: value.AppID, FileCount: len(value.Files), ChunkCount: len(value.Chunks),
	}, library, lua)
	if err != nil {
		t.Fatal(err)
	}
	r.plan = value
	if err := r.prepareStaging(); err != nil {
		t.Fatal(err)
	}
	if _, err := r.buildPresent(ctx); err != nil {
		t.Fatal(err)
	}
	defer r.closeFiles()
	result := make(chan error, 1)
	go func() { result <- r.receiveData(ctx) }()
	defer func() {
		cancel()
		closeTransport()
		select {
		case <-result:
		case <-time.After(time.Second):
			t.Error("incomplete receive did not stop")
		}
	}()
	if err := client.write(protocol.Frame{Type: protocol.FrameFinish, Payload: protocol.EncodeFinish(protocol.Finish{Status: "finish"})}); err != nil {
		t.Fatal(err)
	}
	frame, err := client.read()
	if err != nil {
		t.Fatal(err)
	}
	finish, err := protocol.DecodeFinish(frame.Payload)
	if frame.Type != protocol.FrameFinishResult || err != nil || finish.Status != "failed" || finish.Message != "transfer is incomplete" {
		t.Fatalf("incomplete transfer received success: frame=%d result=%+v error=%v", frame.Type, finish, err)
	}
	if _, err := os.Stat(filepath.Join(library, "steamapps", "appmanifest_777.acf")); !os.IsNotExist(err) {
		t.Fatal("incomplete transfer published an app manifest")
	}
}

func awaitSessionDetached(t *testing.T, instance *Engine, id string) {
	t.Helper()
	deadline := time.Now().Add(time.Second)
	for {
		runtime := instance.session(id)
		runtime.mu.Lock()
		detached := runtime.conn == nil && !runtime.sendProgress
		runtime.mu.Unlock()
		if detached {
			return
		}
		if time.Now().After(deadline) {
			t.Fatal("completed data exchange retained its peer connection")
		}
		time.Sleep(time.Millisecond)
	}
}
