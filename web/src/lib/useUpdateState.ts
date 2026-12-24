import { useQuery } from '@tanstack/react-query'
import { api } from '../api/client'

/** What the phone is fetching right now, if anything. */
export const useUpdateState = () =>
  useQuery({ queryKey: ['update'], queryFn: api.updateState, refetchInterval: (q) => (q.state.data?.step ? 700 : 5000) }).data
