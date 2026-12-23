// Stand-in for the few wxWidgets names the copied KiCad code uses, so wxWidgets itself is not needed.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

class wxString : public std::string
{
public:
    using std::string::string;
    wxString() {}
    wxString( const std::string& s ) : std::string( s ) {}

    bool IsEmpty() const { return empty(); }
    bool IsSameAs( const wxString& s ) const { return *this == s; }
    const char* ToUTF8() const { return c_str(); }
    const char* utf8_str() const { return c_str(); }
    std::string ToStdString() const { return *this; }

    wxString&   Append( const wxString& s ) { append( s ); return *this; }
    void        RemoveLast() { pop_back(); }

    template <typename... A> static wxString Format( const wxString& aFormat, const A&... a )
    {
        int n = snprintf( nullptr, 0, aFormat.c_str(), plain( a )... );
        std::string out( n + 1, 0 );
        snprintf( out.data(), n + 1, aFormat.c_str(), plain( a )... );
        out.resize( n );
        return out;
    }

private:
    template <typename T> static T plain( const T& v ) { return v; }
    template <size_t N> static const char* plain( const char ( &v )[N] ) { return v; }
    static const char* plain( const wxString& v ) { return v.c_str(); }
    static const char* plain( const std::string& v ) { return v.c_str(); }
};

template <> struct std::hash<wxString> : std::hash<std::string> {};

#define wxT( s ) s
#define wxS( s ) s
#define _( s ) wxString( s )
#define wxEmptyString wxString()

// Tracing is for KiCad's developers. The arguments stay unused, as in a release build of KiCad.
#define wxLogTrace( ... ) ( (void) 0 )
#define wxLogDebug( ... ) ( (void) 0 )
#define wxLogWarning( ... ) ( (void) 0 )
#define wxLogError( ... ) ( (void) 0 )
#define wxASSERT( c ) ( (void) 0 )
#define wxASSERT_MSG( c, m ) ( (void) 0 )
#define wxFAIL ( (void) 0 )
#define wxFAIL_MSG( m ) ( (void) 0 )
#define wxCHECK( c, r ) do { if( !( c ) ) return r; } while( 0 )
#define wxCHECK_MSG( c, r, m ) do { if( !( c ) ) return r; } while( 0 )
#define wxCHECK_RET( c, m ) do { if( !( c ) ) return; } while( 0 )
#define wxCHECK2_MSG( c, op, m ) do { if( !( c ) ) { op; } } while( 0 )
#define wxCHECK2( c, op ) do { if( !( c ) ) { op; } } while( 0 )

struct wxLog
{
    static void EnableLogging( bool = true ) {}
};

struct wxLongLong
{
    long long v;
    long long GetValue() const { return v; }
};

inline wxLongLong wxGetLocalTimeMillis()
{
    using namespace std::chrono;
    return { duration_cast<milliseconds>( steady_clock::now().time_since_epoch() ).count() };
}
