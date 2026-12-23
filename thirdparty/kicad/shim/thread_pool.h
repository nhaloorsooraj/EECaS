// KiCad shares work between threads here only for worlds far larger than a workbench board.
#pragma once
#include <cstddef>

struct thread_pool
{
    struct future { void wait() const {} void get() const {} };
    size_t get_thread_count() const { return 1; }
    template <typename F> future submit_blocks( size_t aFirst, size_t aEnd, F&& aWork, size_t = 0 )
    {
        aWork( aFirst, aEnd );
        return {};
    }
    template <typename F> future submit_loop( size_t aFirst, size_t aEnd, F&& aWork, size_t = 0 )
    {
        for( size_t i = aFirst; i < aEnd; i++ ) aWork( i );
        return {};
    }
};

inline thread_pool& GetKiCadThreadPool()
{
    static thread_pool tp;
    return tp;
}
