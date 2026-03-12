import { useMemo } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getSplitExpenses, addSplitExpense, deleteSplitExpense, getSettlements, addSettlement, deleteSettlement } from '../services/split';
import { getFriends, addFriend, removeFriend } from '../services/friends';
import type { FriendBalance, UserProfile } from '../types/models';

// ── Friends ──

export function useFriends(userId: string | undefined) {
  return useQuery({
    queryKey: ['friends', userId],
    queryFn: () => getFriends(userId!),
    enabled: !!userId,
  });
}

export function useAddFriend() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: ({ currentUid, currentProfile, friendProfile }: {
      currentUid: string;
      currentProfile: { displayName: string; email: string };
      friendProfile: UserProfile;
    }) => addFriend(currentUid, currentProfile, friendProfile),
    onSuccess: (_, variables) => {
      queryClient.invalidateQueries({ queryKey: ['friends', variables.currentUid] });
    },
  });
}

export function useRemoveFriend() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: ({ currentUid, friendUid }: { currentUid: string; friendUid: string }) =>
      removeFriend(currentUid, friendUid),
    onSuccess: (_, variables) => {
      queryClient.invalidateQueries({ queryKey: ['friends', variables.currentUid] });
    },
  });
}

// ── Split Expenses ──

export function useSplitExpenses(userId: string | undefined) {
  return useQuery({
    queryKey: ['splitExpenses', userId],
    queryFn: () => getSplitExpenses(userId!),
    enabled: !!userId,
  });
}

export function useAddSplitExpense() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: addSplitExpense,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['splitExpenses'] });
      queryClient.invalidateQueries({ queryKey: ['settlements'] });
    },
  });
}

export function useDeleteSplitExpense() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: deleteSplitExpense,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['splitExpenses'] });
    },
  });
}

// ── Settlements ──

export function useSettlements(userId: string | undefined) {
  return useQuery({
    queryKey: ['settlements', userId],
    queryFn: () => getSettlements(userId!),
    enabled: !!userId,
  });
}

export function useAddSettlement() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: addSettlement,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['settlements'] });
      queryClient.invalidateQueries({ queryKey: ['splitExpenses'] });
    },
  });
}

export function useDeleteSettlement() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: deleteSettlement,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['settlements'] });
    },
  });
}

// ── Computed Balances ──

export function useFriendBalances(
  userId: string | undefined,
  currency: string
) {
  const { data: splitExpenses } = useSplitExpenses(userId);
  const { data: settlements } = useSettlements(userId);
  const { data: friends } = useFriends(userId);

  return useMemo(() => {
    if (!userId || !friends) return [];

    const balanceMap = new Map<string, number>();

    // Process split expenses
    if (splitExpenses) {
      for (const exp of splitExpenses) {
        const paidBy = exp.paidBy;
        for (const [uid, share] of Object.entries(exp.splitAmounts)) {
          if (uid === paidBy) continue; // payer doesn't owe themselves

          if (paidBy === userId) {
            // Someone else owes me
            balanceMap.set(uid, (balanceMap.get(uid) || 0) + share);
          } else if (uid === userId) {
            // I owe someone else
            balanceMap.set(paidBy, (balanceMap.get(paidBy) || 0) - share);
          }
        }
      }
    }

    // Process settlements
    if (settlements) {
      for (const s of settlements) {
        if (s.fromUid === userId) {
          // I paid someone → reduce what I owe them (or they owe me more)
          balanceMap.set(s.toUid, (balanceMap.get(s.toUid) || 0) - s.amount);
        } else if (s.toUid === userId) {
          // Someone paid me → reduce what they owe me
          balanceMap.set(s.fromUid, (balanceMap.get(s.fromUid) || 0) - s.amount);
        }
      }
    }

    // Map to FriendBalance objects
    const friendMap = new Map(friends.map((f) => [f.friendUid, f]));
    const balances: FriendBalance[] = [];

    for (const [friendUid, netBalance] of balanceMap.entries()) {
      if (Math.abs(netBalance) < 0.01) continue; // skip zero balances
      const friend = friendMap.get(friendUid);
      balances.push({
        friendUid,
        displayName: friend?.displayName || friendUid,
        email: friend?.email || '',
        netBalance, // positive = they owe you, negative = you owe them
        currency,
      });
    }

    // Sort: largest absolute balance first
    balances.sort((a, b) => Math.abs(b.netBalance) - Math.abs(a.netBalance));
    return balances;
  }, [userId, splitExpenses, settlements, friends, currency]);
}
