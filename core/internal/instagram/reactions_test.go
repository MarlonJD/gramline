package instagram

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"go.mau.fi/mautrix-meta/pkg/instameow/slidetypes"
)

func TestHistoryPreservesReactionsAndIdentifiesActionLogs(t *testing.T) {
	var messages slidetypes.SlideMessages
	err := json.Unmarshal([]byte(`{"edges":[{"node":{"id":"post","sender_fbid":"2","text_body":"Shared reel","reactions":[null,{},
		{"sender_fbid":"9007199254740993","reaction":"😂","reaction_timestamp_ms":"1700000000100","log_message_id":"reaction-log"}]}},
		{"node":{"id":"reaction-log","content":{"__typename":"SlideMessageAdminText","is_reaction_action_log":true,"text_fragments":[{"plaintext":"Reacted 😂 to your message"}]}}},
		{"node":{"id":"unknown-attachment"}}],"page_info":{"end_cursor":"next","has_next_page":true}}`), &messages)
	if err != nil {
		t.Fatal(err)
	}
	page := convertPage(&messages, "thread", "2")
	if len(page.Messages) != 3 || page.Cursor != "next" || !page.HasMore {
		t.Fatalf("lost history entries or pagination: %+v", page)
	}
	reactions := page.Messages[0].Reactions
	if len(reactions) != 1 || reactions[0].SenderID != "9007199254740993" || reactions[0].Emoji != "😂" || reactions[0].LogMessageID != "reaction-log" || reactions[0].Timestamp != 1700000000100 {
		t.Fatalf("reaction was lost or changed: %+v", reactions)
	}
	if page.Messages[1].Kind != "reaction_log" || page.Messages[1].Text != "Reacted 😂 to your message" {
		t.Fatal("reaction action log became an attachment")
	}
	if page.Messages[2].Kind != "attachment" || page.Messages[2].Reactions == nil {
		t.Fatal("unknown attachment was hidden or empty history reaction snapshot omitted")
	}
	encoded, err := json.Marshal(page.Messages[2])
	if err != nil || !strings.Contains(string(encoded), `"reactions":[]`) {
		t.Fatal("empty reaction snapshot was not encoded explicitly")
	}
	live := convertMessage(&slidetypes.Message{ID: "post"}, "thread", "2")
	if live.Reactions != nil {
		t.Fatal("live message without reaction state would erase known reactions")
	}
}

func TestReactionDeltasKeepTargetAndLogOnlyRemoval(t *testing.T) {
	b, _, sink := fixture()
	for _, input := range []string{
		`{"type":"SlideUQPPCreateReaction","message_id":"post","reaction":{"sender_fbid":"3","reaction":"😂","reaction_timestamp_ms":"123","log_message_id":"log"}}`,
		`{"type":"SlideUQPPDeleteReaction","message_id":"log","reaction":{"log_message_id":"log"}}`,
	} {
		var payload struct {
			Type string `json:"type"`
		}
		if err := json.Unmarshal([]byte(input), &payload); err != nil {
			t.Fatal(err)
		}
		delta := &slidetypes.Delta{ThreadIGID: "thread"}
		if payload.Type == "SlideUQPPCreateReaction" {
			value := &slidetypes.CreateReactionEvent{}
			if err := json.Unmarshal([]byte(input), value); err != nil {
				t.Fatal(err)
			}
			delta.Data = value
		} else {
			value := &slidetypes.DeleteReactionEvent{}
			if err := json.Unmarshal([]byte(input), value); err != nil {
				t.Fatal(err)
			}
			delta.Data = value
		}
		if err := b.event(context.Background(), delta); err != nil {
			t.Fatal(err)
		}
	}
	if sink.count("reaction") != 2 || sink.count("message") != 0 || sink.count("sync_required") != 0 {
		t.Fatalf("reaction deltas produced messages or full synchronization: %+v", sink.events)
	}
	created := sink.events[0].value.(ReactionUpdate)
	removed := sink.events[1].value.(ReactionUpdate)
	if created.ThreadID != "thread" || created.MessageID != "post" || created.Reaction.Emoji != "😂" || created.Removed {
		t.Fatalf("invalid creation: %+v", created)
	}
	if !removed.Removed || removed.Reaction.LogMessageID != "log" || removed.Reaction.SenderID != "" || removed.Reaction.Timestamp != 0 {
		t.Fatalf("log-only deletion cannot be resolved: %+v", removed)
	}
}

func TestLiveReactionAdminLogAndPreviewAreNotAttachments(t *testing.T) {
	b, _, sink := fixture()
	message := &slidetypes.Message{ID: "log", Content: slidetypes.MessageContentWrapper{Content: &slidetypes.MessageContentAdminText{IsReactionActionLog: true}}}
	if err := b.event(context.Background(), &slidetypes.Delta{ThreadIGID: "thread", Data: &slidetypes.AdminMessageEvent{Message: message}}); err != nil {
		t.Fatal(err)
	}
	if sink.events[0].value.(Message).Kind != "reaction_log" {
		t.Fatal("live reaction log became a normal message")
	}
	thread := convertThread(&slidetypes.ThreadInfo{ID: "thread", SlideMessages: &slidetypes.SlideMessages{Edges: []slidetypes.Node[*slidetypes.Message]{{Node: message}}}}, "2")
	if thread.Preview != "Reacted to a message" {
		t.Fatal("conversation preview described a reaction as an attachment")
	}
}
