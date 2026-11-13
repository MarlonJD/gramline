package instagram

import (
	"strconv"

	"go.mau.fi/mautrix-meta/pkg/instameow/slidetypes"
)

type Reaction struct {
	SenderID     string `json:"senderID"`
	Emoji        string `json:"emoji"`
	Timestamp    int64  `json:"timestamp"`
	LogMessageID string `json:"logMessageID"`
}

type ReactionUpdate struct {
	ThreadID  string   `json:"threadID"`
	MessageID string   `json:"messageID"`
	Reaction  Reaction `json:"reaction"`
	Removed   bool     `json:"removed"`
}

func convertReaction(r *slidetypes.Reaction) Reaction {
	result := Reaction{Emoji: r.Reaction, LogMessageID: r.LogMessageID}
	if r.SenderFBID != 0 {
		result.SenderID = strconv.FormatInt(r.SenderFBID, 10)
	}
	if !r.ReactionTimestampMS.IsZero() {
		result.Timestamp = r.ReactionTimestampMS.UnixMilli()
	}
	return result
}

func convertReactions(reactions []*slidetypes.Reaction) []Reaction {
	if reactions == nil {
		return nil
	}
	result := make([]Reaction, 0, len(reactions))
	for _, reaction := range reactions {
		if reaction != nil && reaction.SenderFBID != 0 && reaction.Reaction != "" {
			result = append(result, convertReaction(reaction))
		}
	}
	return result
}
