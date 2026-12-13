package JettyNat

import (
	"context"
	"core/account"
	"time"
)

const (
	accountPeersRefresh  = 30 * time.Second
	accountPeersTTL      = 90 * time.Second
	accountLookupTimeout = 4 * time.Second
	accountMissCooldown  = 2 * time.Second
)

// accountPeerSync is guarded by AppConfig.mu.
type accountPeerSync struct {
	ctx      context.Context
	lookup   func(context.Context) (map[string]string, error)
	pending  chan struct{}
	lastMiss time.Time
}

// RefreshAccountPeers maintains account trust independently of the manual whitelist.
func (a *AppConfig) RefreshAccountPeers(ctx context.Context, dir string) {
	client, err := account.DefaultClient()
	if err != nil {
		return
	}
	a.mu.Lock()
	a.accountPeerSync.ctx = ctx
	a.accountPeerSync.lookup = func(request context.Context) (map[string]string, error) {
		return client.Peers(request, dir)
	}
	a.mu.Unlock()

	ticker := time.NewTicker(accountPeersRefresh)
	defer ticker.Stop()
	for ctx.Err() == nil {
		a.refreshAccountPeerList(ctx, "")
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

// An authenticated peer can arrive before the next scheduled sync. Share one
// request across handshakes and rate-limit requests triggered by unknown keys.
func (a *AppConfig) refreshAccountPeerList(ctx context.Context, remoteKey string) {
	if remoteKey != "" {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, accountLookupTimeout)
		defer cancel()
	}
	for ctx.Err() == nil {
		a.mu.Lock()
		sync := &a.accountPeerSync
		if sync.lookup == nil || sync.ctx.Err() != nil {
			a.mu.Unlock()
			return
		}
		done := sync.pending
		if remoteKey != "" && (a.isKeyAllowedLocked(remoteKey) || done == nil && time.Since(sync.lastMiss) < accountMissCooldown) {
			a.mu.Unlock()
			return
		}
		started := done == nil
		if started {
			done = make(chan struct{})
			sync.pending = done
			go a.fetchAccountPeers(sync.ctx, sync.lookup, done, remoteKey != "")
		}
		a.mu.Unlock()

		select {
		case <-ctx.Done():
			return
		case <-done:
			if started || remoteKey == "" {
				return
			}
		}
	}
}

func (a *AppConfig) fetchAccountPeers(ctx context.Context, lookup func(context.Context) (map[string]string, error), done chan struct{}, onDemand bool) {
	request, cancel := context.WithTimeout(ctx, accountLookupTimeout)
	defer cancel()
	peers, err := lookup(request)
	a.mu.Lock()
	previous := a.accountPeers
	if ctx.Err() == nil && (err == nil || account.DeviceAuthorizationRejected(err)) {
		a.accountPeers = peers
		a.accountPeersUntil = time.Now().Add(accountPeersTTL)
	} else if !time.Now().Before(a.accountPeersUntil) {
		a.accountPeers = nil
	}
	var removed []string
	for key := range previous {
		if _, present := a.accountPeers[key]; !present {
			removed = append(removed, key)
		}
	}
	if onDemand {
		a.accountPeerSync.lastMiss = time.Now()
	}
	a.accountPeerSync.pending = nil
	close(done)
	a.mu.Unlock()
	for _, key := range removed {
		a.EnforcePeerPermissions(key)
	}
}
