// SPDX-License-Identifier: GPL-2.0-or-later
#include <linux/bpf.h>
#include <linux/if_ether.h>
#include <bpf/bpf_endian.h>
#include <bpf/bpf_helpers.h>

struct key {
    __u64 cgroup;
    __u32 family;
    __u8 peer[16];
    __u32 padding;
};
struct counters { __u64 rx, tx; };
struct bucket {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 4096);
    __type(key, struct key);
    __type(value, struct counters);
} first SEC(".maps"), second SEC(".maps");
struct {
    __uint(type, BPF_MAP_TYPE_ARRAY_OF_MAPS);
    __uint(max_entries, 1);
    __type(key, __u32);
    __array(values, struct bucket);
} active SEC(".maps");
const volatile __u32 target_uid = 0;

static __always_inline int account(struct __sk_buff *skb, int ingress)
{
    if (bpf_get_socket_uid(skb) != target_uid)
        return 1;
    struct key k = { .cgroup = bpf_skb_cgroup_id(skb) };
    if (!k.cgroup)
        return 1;
    // cgroup_skb starts at the network header, including on unconnected UDP.
    if (skb->protocol == bpf_htons(ETH_P_IP)) {
        k.family = 4;
        if (bpf_skb_load_bytes(skb, ingress ? 12 : 16, k.peer, 4))
            return 1;
    } else if (skb->protocol == bpf_htons(ETH_P_IPV6)) {
        k.family = 6;
        if (bpf_skb_load_bytes(skb, ingress ? 8 : 24, k.peer, 16))
            return 1;
    } else {
        return 1;
    }

    __u32 slot = 0;
    void *traffic = bpf_map_lookup_elem(&active, &slot);
    if (!traffic)
        return 1;
    struct counters *v = bpf_map_lookup_elem(traffic, &k);
    if (!v) {
        struct counters zero = {};
        bpf_map_update_elem(traffic, &k, &zero, BPF_NOEXIST);
        v = bpf_map_lookup_elem(traffic, &k);
        if (!v) {
            // Userspace reserves key zero to flag an incomplete window.
            struct key loss = {};
            struct counters *flag = bpf_map_lookup_elem(traffic, &loss);
            if (flag)
                __sync_fetch_and_add(&flag->rx, 1);
            return 1;
        }
    }
    if (ingress)
        __sync_fetch_and_add(&v->rx, skb->len);
    else
        __sync_fetch_and_add(&v->tx, skb->len);
    return 1; // An accounting hook must always allow the packet.
}

SEC("cgroup_skb/ingress") int netwatch_rx(struct __sk_buff *skb) { return account(skb, 1); }
SEC("cgroup_skb/egress") int netwatch_tx(struct __sk_buff *skb) { return account(skb, 0); }
char LICENSE[] SEC("license") = "GPL";
