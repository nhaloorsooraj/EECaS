// Part of EECaS. Licence: GPLv3 or later, like KiCad.
//
// Runs KiCad's push and shove router (PNS) for the workbench, over stdin and stdout.
// Takes the place of KiCad's pcbnew/router/pns_kicad_iface.cpp.
//
// Sizes are in mm. Layers count from the front, 0, to the back. Net -1 and item -1 mean none.
//
// The board. These lines have no answer:
//   board layers clearance edge hole_to_hole min_track     starts a new board
//   net id name
//   pad id net layer x y drill plated r n x y ...          layer -1: on all. Shape as in app/pcb/pcb_board.gd
//   track id net layer width x y x y
//   via id net x y size drill top bottom                   the layers it ends on
//   rule net clearance                                     of one net, where it is more than that of the board
//   keepout layer tracks vias n x y ...                    an area without them, 1 for not allowed. layer -1: on all
// Rules that ask for other distances, as a table (app/pcb/rule_table.gd). Without `families` only the lines above count:
//   place number layer n x y ...                           an area that a rule names, from 1 on. The last one wins
//   families n places                                      kinds of copper, and how many places there are. After the places
//   kin net tracks vias                                    the families of what is drawn for a net
//   member id family                                       the family of a pad, track or via that is there
//   gap layer place family place family distance           of two families, each in its place. Place 0: in none
//   rim layer place family distance                        to the edge of the board
//   vialayers top bottom                                   of the vias that are drawn next, before size
//   edge x y x y
//   size track via drill pair_width pair_gap               of what is drawn next
//   mode shove|walk|mark                                   what happens to copper in the way
// Commands, each with one line as answer, "ok;..." or "fail;reason":
//   sync                        the board is complete
//   route x y layer             a track. pair x y layer: two tracks of a differential pair, nets that end in P and N or + and -
//   tune x y layer              matches a length. tunepair, tuneskew: for a differential pair
//   meander target min max spacing single       target length and shape, after tune
//   drag x y layer              a track or via, and what is joined to it
//   move x y
//   fix x y, fix                "done 1" in the answer if this ended the track
//   undo, putvia, flip, layer n, size (as above), finish
//   stop                        ends it. What was fixed is in the answer
//   cancel                      ends it without a change
//   quit
// Filled areas, apart from the board:
//   pour min_width n x y ...    starts an area with this outline
//   cut r n x y ...             takes a shape out, grown by r. These two have no answer
//   bar r x y x y                joins a pad to it, if the second point is in the area. No answer
//   poured                      answers with the pieces that are left, "area n x y ...". A hole is joined to the edge by a slit
// Parts of an answer:
//   hide id                     this item of the board is replaced while drawing
//   track head bad layer width net x y x y
//   via head bad size drill net x y top bottom
//   end x y layer via net       where the new track ends
//   length mm state             of the tuned track: short, long or tuned
//   gone id, and track and via as above         after fix or stop: the changes of the board
#include <cmath>
#include <cstring>
#include <iostream>
#include <map>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include <convert_basic_shapes_to_polygon.h>
#include <geometry/shape_circle.h>
#include <geometry/shape_segment.h>
#include <geometry/shape_simple.h>
#include <kicad_board.h>

#include "pns_arc.h"
#include "pns_debug_decorator.h"
#include "pns_drag_algo.h"
#include "pns_line.h"
#include "pns_meander_placer_base.h"
#include "pns_node.h"
#include "pns_placement_algo.h"
#include "pns_router.h"
#include "pns_segment.h"
#include "pns_solid.h"
#include "pns_via.h"

// === CONTROL KNOBS ===
constexpr int    CLEARANCE_EPSILON = 500; // nm, as in KiCad: rounding must not look like a violation
constexpr int    PICK_SLOP = 10000;       // nm
constexpr int    ARC_ERROR = 5000;        // nm
constexpr double TUNE_TOLERANCE = 0.1;    // mm

using namespace PNS;

// A strange project can have any number. KiCad counts in nm with 32 bits, and multiplies some sizes by up to 30.
static const double MOST_SIZE = 50, FURTHEST = 1000;      // mm
static const int    MOST_POINTS = 1000000;
static double within( double v, double most ) { return std::isfinite( v ) ? std::clamp( v, -most, most ) : 0; }
static int    nm( double mm ) { return (int) std::lround( within( mm, MOST_SIZE ) * 1e6 ); }
static double mm( long long v ) { return v / 1e6; }

struct WORLD
{
    int layers = 2, clearance = 200000, edge = 400000, holeToHole = 250000, minTrack = 150000;
    int pairGap = 200000;
    int viaTop = 0, viaBottom = -1;                  // of the next via, -1: the last layer
    std::map<int, int>                               clearances;       // net -> what it needs
    std::map<const BOARD_ITEM*, std::pair<bool, bool>> keepouts;       // no tracks, no vias
    struct AREA { int place, layer; BOX2I box; std::unique_ptr<SHAPE_SIMPLE> shape; };
    std::vector<AREA>                                areas;
    // The workbench's own rules as numbers. Copper that they do not tell apart is one family. No families: there are no such rules.
    int                                              families = 0, places = 0;
    std::map<int, std::pair<int, int>>               kin;               // net -> family of its tracks, of its vias
    std::map<int, int>                               members;           // item of the workbench -> family
    std::vector<int>                                 gaps, rims;        // of each layer and two states (place and family), of each layer and state

    int state( int aPlace, int aFamily ) const { return aPlace * families + aFamily; }
    int states() const { return ( places + 1 ) * families; }
    bool isState( int aLayer, int aPlace, int aFamily ) const
    {
        return aLayer >= 0 && aLayer < layers && aPlace >= 0 && aPlace <= places && aFamily >= 0 && aFamily < families;
    }
    std::map<int, std::unique_ptr<NETINFO_ITEM>> nets;
    NETINFO_ITEM                                 loose{ -1, "" };
    std::vector<std::unique_ptr<BOARD_ITEM>>     owned;
    std::vector<std::unique_ptr<ITEM>>           items;

    NETINFO_ITEM* net( int aId )
    {
        auto it = nets.find( aId );
        return it == nets.end() ? nullptr : it->second.get();
    }
    NETINFO_ITEM* named( const std::string& aName )
    {
        for( auto& [id, n] : nets )
            if( n->GetNetname() == aName )
                return n.get();
        return nullptr;
    }
};

// As BOARD::MatchDpSuffix in KiCad. 1 for P, -1 for N, 0 if the net is not one of a pair.
static int matchPair( const std::string& aName, std::string& aOther )
{
    int at = (int) aName.size() - 1;
    while( at >= 0 && ( isdigit( (unsigned char) aName[at] ) || aName[at] == '_' ) )
        at--;
    if( at < 0 )
        return 0;
    const char* from = "PN+-";
    const char* to = "NP-+";
    const char* hit = strchr( from, aName[at] );
    if( !hit || !*hit )
        return 0;
    aOther = aName;
    aOther[at] = to[hit - from];
    return *hit == 'P' || *hit == '+' ? 1 : -1;
}

static bool isEdge( const ITEM* aItem ) { return aItem && aItem->Parent() && aItem->Parent()->GetLayer() == Edge_Cuts; }
static int  netId( NET_HANDLE aNet ) { return aNet ? static_cast<NETINFO_ITEM*>( aNet )->GetNetCode() : -1; }

class RULES : public RULE_RESOLVER
{
public:
    RULES( WORLD& aWorld ) : m_w( aWorld ) {}

    int Clearance( const ITEM* aA, const ITEM* aB, bool aUseEpsilon ) override
    {
        int rv = m_w.clearance;
        if( aB )
        {
            const bool holes = aA->OfKind( ITEM::HOLE_T ) && aB->OfKind( ITEM::HOLE_T );
            if( holes )
                rv = m_w.holeToHole;
            else if( isEdge( aA ) || isEdge( aB ) )
                rv = m_w.families ? rim( isEdge( aA ) ? aB : aA ) : m_w.edge;
            else if( aA->Net() && aA->Net() == aB->Net() )
                return -1;
            else if( m_w.families )
                rv = gap( aA, aB );
            else
                rv = std::max( { rv, own( aA ), own( aB ) } );
        }
        return aUseEpsilon ? std::max( 0, rv - CLEARANCE_EPSILON ) : rv;
    }
    NET_HANDLE DpCoupledNet( NET_HANDLE aNet ) override
    {
        std::string other;
        return aNet && matchPair( NetName( aNet ), other ) ? m_w.named( other ) : nullptr;
    }
    int DpNetPolarity( NET_HANDLE aNet ) override
    {
        std::string other;
        return aNet ? matchPair( NetName( aNet ), other ) : 0;
    }
    bool DpNetPair( const ITEM* aItem, NET_HANDLE& aNetP, NET_HANDLE& aNetN ) override
    {
        if( !aItem || !aItem->Net() )
            return false;
        NET_HANDLE other = DpCoupledNet( aItem->Net() );
        if( !other )
            return false;
        const bool positive = DpNetPolarity( aItem->Net() ) > 0;
        aNetP = positive ? aItem->Net() : other;
        aNetN = positive ? other : aItem->Net();
        return true;
    }
    int      NetCode( NET_HANDLE aNet ) override { return netId( aNet ); }
    wxString NetName( NET_HANDLE aNet ) override
    {
        return aNet ? static_cast<NETINFO_ITEM*>( aNet )->GetNetname() : wxString();
    }
    bool IsInNetTie( const ITEM* ) override { return false; }
    bool IsNetTieExclusion( const ITEM*, const VECTOR2I&, const ITEM* ) override { return false; }
    bool IsDrilledHole( const ITEM* aItem ) override { return aItem && aItem->OfKind( ITEM::HOLE_T ); }
    bool IsNonPlatedSlot( const ITEM* ) override { return false; }
    bool IsKeepout( const ITEM* aObstacle, const ITEM* aItem, bool* aEnforce ) override
    {
        auto it = m_w.keepouts.find( aObstacle->Parent() );
        if( !aObstacle->Parent() || it == m_w.keepouts.end() )
            return false;
        *aEnforce = aItem->OfKind( ITEM::VIA_T ) ? it->second.second
                                                 : aItem->OfKind( ITEM::SEGMENT_T | ITEM::LINE_T | ITEM::ARC_T ) && it->second.first;
        return true;
    }
    int  ClearanceEpsilon() const override { return CLEARANCE_EPSILON; }

    bool QueryConstraint( CONSTRAINT_TYPE aType, const ITEM* aA, const ITEM* aB, int, CONSTRAINT* aOut ) override
    {
        switch( aType )
        {
        case CONSTRAINT_TYPE::CT_CLEARANCE: aOut->m_Value.SetMin( m_w.clearance ); return true;
        case CONSTRAINT_TYPE::CT_EDGE_CLEARANCE: aOut->m_Value.SetMin( m_w.edge ); return true;
        case CONSTRAINT_TYPE::CT_HOLE_TO_HOLE: aOut->m_Value.SetMin( m_w.holeToHole ); return true;
        case CONSTRAINT_TYPE::CT_WIDTH: aOut->m_Value.SetMin( m_w.minTrack ); return true;
        case CONSTRAINT_TYPE::CT_DIFF_PAIR_GAP:
            aOut->m_Value.SetMin( m_w.pairGap );
            aOut->m_Value.SetOpt( m_w.pairGap );
            aOut->m_Value.SetMax( m_w.pairGap );
            return true;
        default: return false;
        }
    }

private:
    static bool isIn( const ITEM* aItem, const WORLD::AREA& aArea )
    {
        if( aArea.layer >= 0 && !aItem->Layers().Overlaps( aArea.layer ) )
            return false;
        const SHAPE* shape = aItem->Shape( aArea.layer < 0 ? aItem->Layers().Start() : aArea.layer );
        return shape && aArea.box.Intersects( shape->BBox() ) && static_cast<const SHAPE*>( aArea.shape.get() )->Collide( shape, 0 );
    }

    /// Family and place of a piece of copper, -1 for what is none.
    int stateOf( const ITEM* aItem, int aLayer ) const
    {
        if( aItem->OfKind( ITEM::HOLE_T ) && aItem->ParentPadVia() )
            aItem = aItem->ParentPadVia();
        int         family = -1;
        BOARD_ITEM* parent = aItem->Parent();
        if( parent && !m_w.keepouts.count( parent ) )
        {
            auto it = m_w.members.find( parent->m_Uuid );
            if( it != m_w.members.end() )
                family = it->second;
        }
        if( family < 0 )
        {
            auto it = m_w.kin.find( netId( aItem->Net() ) );
            if( it == m_w.kin.end() )
                return -1;
            family = aItem->OfKind( ITEM::VIA_T ) ? it->second.second : it->second.first;
        }
        int place = 0;
        for( const WORLD::AREA& area : m_w.areas )
            if( area.layer == aLayer && isIn( aItem, area ) )
                place = area.place;
        return m_w.state( place, family );
    }

    /// The largest distance of all layers that both are on.
    int gap( const ITEM* aA, const ITEM* aB ) const
    {
        int rv = -1;
        for( int layer = 0; layer < m_w.layers; layer++ )
        {
            if( !aA->Layers().Overlaps( layer ) || !aB->Layers().Overlaps( layer ) )
                continue;
            const int a = stateOf( aA, layer ), b = stateOf( aB, layer );
            rv = std::max( rv, a < 0 || b < 0 ? m_w.clearance : m_w.gaps[( layer * m_w.states() + a ) * m_w.states() + b] );
        }
        return rv < 0 ? m_w.clearance : rv;
    }

    int rim( const ITEM* aItem ) const
    {
        int rv = -1;
        for( int layer = 0; layer < m_w.layers; layer++ )
        {
            if( !aItem->Layers().Overlaps( layer ) )
                continue;
            const int a = stateOf( aItem, layer );
            rv = std::max( rv, a < 0 ? m_w.edge : m_w.rims[layer * m_w.states() + a] );
        }
        return rv < 0 ? m_w.edge : rv;
    }

    int own( const ITEM* aItem ) const
    {
        auto it = m_w.clearances.find( netId( aItem->Net() ) );
        return it == m_w.clearances.end() ? 0 : it->second;
    }

    WORLD& m_w;
};

class IFACE : public ROUTER_IFACE
{
public:
    IFACE( WORLD& aWorld ) : m_w( aWorld ), m_rules( aWorld ) {}

    std::ostringstream out;

    void SyncWorld( NODE* aNode ) override
    {
        m_node = aNode;
        for( std::unique_ptr<ITEM>& item : m_w.items )
        {
            switch( item->Kind() )
            {
            case ITEM::SOLID_T: aNode->Add( std::unique_ptr<SOLID>( static_cast<SOLID*>( item.release() ) ) ); break;
            case ITEM::VIA_T: aNode->Add( std::unique_ptr<VIA>( static_cast<VIA*>( item.release() ) ) ); break;
            default: aNode->Add( std::unique_ptr<SEGMENT>( static_cast<SEGMENT*>( item.release() ) ), true ); break;
            }
        }
        m_w.items.clear();
        aNode->SetRuleResolver( &m_rules );
        int most = std::max( { m_w.clearance, m_w.edge, m_w.holeToHole } );
        for( auto& [net, clearance] : m_w.clearances )
            most = std::max( most, clearance );
        for( const std::vector<int>* list : { &m_w.gaps, &m_w.rims } )
            for( int least : *list )
                most = std::max( most, least );
        aNode->SetMaxClearance( most + CLEARANCE_EPSILON );
    }

    void AddItem( ITEM* aItem ) override { write( aItem, 0 ); }
    void UpdateItem( ITEM* aItem ) override
    {
        RemoveItem( aItem );
        write( aItem, 0 );
    }
    void RemoveItem( ITEM* aItem ) override
    {
        if( aItem->Parent() )
            out << ";gone " << aItem->Parent()->m_Uuid;
    }
    void Commit() override {}

    void EraseView() override { out.str( "" ); }
    void DisplayItem( const ITEM* aItem, int, bool, int aFlags ) override { write( aItem, aFlags & PNS_HEAD ); }
    void HideItem( ITEM* aItem ) override
    {
        if( aItem->Parent() )
            out << ";hide " << aItem->Parent()->m_Uuid;
    }

    bool IsAnyLayerVisible( const PNS_LAYER_RANGE& ) const override { return true; }
    bool IsItemVisible( const ITEM* ) const override { return true; }
    bool IsFlashedOnLayer( const ITEM* aItem, int aLayer ) const override { return aItem->Layers().Overlaps( aLayer ); }
    bool IsFlashedOnLayer( const ITEM* aItem, const PNS_LAYER_RANGE& aLayer ) const override { return aItem->Layers().Overlaps( aLayer ); }
    bool IsPNSCopperLayer( int aLayer ) const override { return aLayer >= 0 && aLayer < m_w.layers; }
    void DisplayPathLine( const SHAPE_LINE_CHAIN&, int ) override {}
    void DisplayRatline( const SHAPE_LINE_CHAIN&, NET_HANDLE ) override {}
    bool ImportSizes( SIZES_SETTINGS&, ITEM*, int, NET_HANDLE, VECTOR2D ) override { return false; }
    int  StackupHeight( int, int ) const override { return 0; }
    int  GetNetCode( NET_HANDLE aNet ) const override { return netId( aNet ); }
    wxString GetNetName( NET_HANDLE aNet ) const override
    {
        return aNet ? static_cast<NETINFO_ITEM*>( aNet )->GetNetname() : wxString();
    }
    void             UpdateNet( NET_HANDLE ) override {}
    // A track that starts at no pad is of one net too, else it would be in its own way after a via.
    NET_HANDLE       GetOrphanedNetHandle() override { return &m_w.loose; }
    NODE*            GetWorld() const override { return m_node; }
    RULE_RESOLVER*   GetRuleResolver() override { return &m_rules; }
    DEBUG_DECORATOR* GetDebugDecorator() override { return nullptr; }

    long long int CalculateRoutedPathLength( const ITEM_SET& aLine, const SOLID*, const SOLID*, const NETCLASS* ) override
    {
        long long sum = 0;
        for( const ITEM* item : aLine.CItems() )
            if( item->OfKind( ITEM::LINE_T ) )
                sum += static_cast<const LINE*>( item )->CLine().Length();
        return sum;
    }
    int64_t CalculateRoutedPathDelay( const ITEM_SET&, const SOLID*, const SOLID*, const NETCLASS* ) override { return 0; }
    int64_t CalculateLengthForDelay( int64_t, int, bool, int, int, const NETCLASS* ) override { return 0; }
    int64_t CalculateDelayForShapeLineChain( const SHAPE_LINE_CHAIN&, int, bool, int, int, const NETCLASS* ) override { return 0; }
    bool GetSignalAggregate( NET_HANDLE, NET_HANDLE, long long& aLength, long long& aDelay ) const override
    {
        aLength = aDelay = 0;
        return false;
    }

    // Same numbering as SetLayersFromPCBNew: B_Cu is 2, the inner layers follow as 4, 6, ...
    PCB_LAYER_ID GetBoardLayerFromPNSLayer( int aLayer ) const override
    {
        if( aLayer == 0 ) return F_Cu;
        if( aLayer == m_w.layers - 1 ) return B_Cu;
        return (PCB_LAYER_ID) ( 2 * aLayer + 2 );
    }
    int GetPNSLayerFromBoardLayer( PCB_LAYER_ID aLayer ) const override
    {
        if( aLayer == F_Cu ) return 0;
        if( aLayer == B_Cu ) return m_w.layers - 1;
        return aLayer / 2 - 1;
    }

    static constexpr int PNS_HEAD = 1;

private:
    void write( const ITEM* aItem, int aHead )
    {
        const int bad = ( aItem->Marker() & MK_VIOLATION ) ? 1 : 0;
        if( aItem->OfKind( ITEM::VIA_T ) )
        {
            const VIA* via = static_cast<const VIA*>( aItem );
            out << ";via " << aHead << ' ' << bad << ' ' << mm( via->Diameter( 0 ) ) << ' ' << mm( via->Drill() ) << ' '
                << netId( via->Net() ) << ' ' << mm( via->Pos().x ) << ' ' << mm( via->Pos().y ) << ' '
                << via->Layers().Start() << ' ' << via->Layers().End();
        }
        else if( aItem->OfKind( ITEM::SEGMENT_T ) )
        {
            const SEGMENT* s = static_cast<const SEGMENT*>( aItem );
            line( aHead, bad, s->Layer(), s->Width(), s->Net(), s->Seg().A, s->Seg().B );
        }
        else if( aItem->OfKind( ITEM::ARC_T | ITEM::LINE_T ) )
        {
            const bool       arc = aItem->OfKind( ITEM::ARC_T );
            SHAPE_LINE_CHAIN chain = arc ? static_cast<const ARC*>( aItem )->CArc().ConvertToPolyline( ARC_ERROR )
                                         : static_cast<const LINE*>( aItem )->CLine();
            const int        width = arc ? static_cast<const ARC*>( aItem )->Width() : static_cast<const LINE*>( aItem )->Width();
            for( int i = 0; i < chain.SegmentCount(); i++ )
                line( aHead, bad, aItem->Layer(), width, aItem->Net(), chain.CSegment( i ).A, chain.CSegment( i ).B );
        }
    }
    void line( int aHead, int aBad, int aLayer, int aWidth, NET_HANDLE aNet, VECTOR2I aA, VECTOR2I aB )
    {
        if( aA == aB )
            return;
        out << ";track " << aHead << ' ' << aBad << ' ' << aLayer << ' ' << mm( aWidth ) << ' ' << netId( aNet ) << ' '
            << mm( aA.x ) << ' ' << mm( aA.y ) << ' ' << mm( aB.x ) << ' ' << mm( aB.y );
    }

    WORLD& m_w;
    RULES  m_rules;
    NODE*  m_node = nullptr;
};

class SERVER
{
public:
    SERVER() : m_settings( nullptr, "" )
    {
        m_meander.m_cornerStyle = MEANDER_STYLE_CHAMFER;
        reset();
    }

    // False to quit.
    bool run( const std::string& aText )
    {
        std::istringstream in( aText );
        std::string        word;
        in >> word;
        if( word == "quit" )
            return false;
        if( describe( word, in ) || word.empty() )
            return true;
        m_iface->out.str( "" );
        std::string answer = command( word, in );
        std::cout << answer << m_iface->out.str() << std::endl;
        return true;
    }

private:
    void reset()
    {
        m_router.reset();
        m_iface.reset();
        m_world = std::make_unique<WORLD>();
        m_iface = std::make_unique<IFACE>( *m_world );
        m_iface->out << std::fixed;
        m_iface->out.precision( 6 );
        m_router = std::make_unique<ROUTER>();
        m_router->SetInterface( m_iface.get() );
        // The board has no round tracks.
        m_settings.SetCornerMode( DIRECTION_45::CORNER_MODE::MITERED_45 );
        m_router->LoadSettings( &m_settings );
    }

    int onBoard( int aLayer ) const { return std::clamp( aLayer, 0, m_world->layers - 1 ); }

    static std::vector<VECTOR2I> points( std::istream& aIn, int aCount )
    {
        std::vector<VECTOR2I> out( std::clamp( aCount, 1, MOST_POINTS ) );
        for( VECTOR2I& p : out )
        {
            double x = 0, y = 0;
            if( !( aIn >> x >> y ) && &p - &out[0] > 1 )
            {
                out.resize( &p - &out[0] );      // the count was wrong
                break;
            }
            // The board file has 0.1 um. Joints must meet exactly, and some places come in as 32 bit numbers.
            p = VECTOR2I( (int) std::lround( within( x, FURTHEST ) * 1e4 ) * 100, (int) std::lround( within( y, FURTHEST ) * 1e4 ) * 100 );
        }
        return out;
    }

    bool describe( const std::string& aWord, std::istream& in )
    {
        WORLD& w = *m_world;
        if( aWord == "board" )
        {
            reset();
            double clearance, edge, holes, least;
            in >> m_world->layers >> clearance >> edge >> holes >> least;
            m_world->layers = std::clamp( m_world->layers, 1, 32 );
            m_world->clearance = nm( clearance );
            m_world->edge = nm( edge );
            m_world->holeToHole = nm( holes );
            m_world->minTrack = nm( least );
        }
        else if( aWord == "net" )
        {
            int         id;
            std::string name;
            in >> id >> std::ws;
            std::getline( in, name );
            if( !w.nets.count( id ) )      // things on the board point to the one that is there
                w.nets[id] = std::make_unique<NETINFO_ITEM>( id, name );
        }
        else if( aWord == "pad" )
            addPad( in );
        else if( aWord == "track" )
        {
            int    id, net, layer;
            double width;
            in >> id >> net >> layer >> width;
            layer = onBoard( layer );
            std::vector<VECTOR2I> p = points( in, 2 );
            auto                  board = std::make_unique<PCB_TRACK>( id );
            board->m_net = w.net( net );
            board->m_layer = m_iface->GetBoardLayerFromPNSLayer( layer );
            auto s = std::make_unique<SEGMENT>( SEG( p[0], p[1] ), board->m_net );
            s->SetWidth( nm( width ) );
            s->SetLayer( layer );
            s->SetParent( board.get() );
            w.owned.push_back( std::move( board ) );
            w.items.push_back( std::move( s ) );
        }
        else if( aWord == "via" )
        {
            int    id, net;
            double size, drill;
            in >> id >> net;
            VECTOR2I at = points( in, 1 )[0];
            int top = 0, bottom = w.layers - 1;
            in >> size >> drill >> top >> bottom;
            bottom = onBoard( bottom );
            top = std::min( onBoard( top ), bottom );
            auto board = std::make_unique<PCB_VIA>( id );
            board->m_net = w.net( net );
            board->m_pos = at;
            board->m_shape = std::make_shared<SHAPE_CIRCLE>( at, nm( size / 2 ) );
            auto v = std::make_unique<VIA>( at, PNS_LAYER_RANGE( top, bottom ), nm( size ), nm( drill ), board->m_net );
            if( top > 0 || bottom < w.layers - 1 )
                v->SetViaType( top > 0 && bottom < w.layers - 1 ? VIATYPE::BURIED : VIATYPE::BLIND );
            v->SetParent( board.get() );
            w.owned.push_back( std::move( board ) );
            w.items.push_back( std::move( v ) );
        }
        else if( aWord == "rule" )
        {
            int    net;
            double clearance;
            in >> net >> clearance;
            w.clearances[net] = nm( clearance );
        }
        else if( aWord == "keepout" )
        {
            int layer, tracks, vias, count;
            in >> layer >> tracks >> vias >> count;
            layer = std::min( layer, w.layers - 1 );
            std::vector<VECTOR2I> p = points( in, count );
            auto                  board = std::make_unique<ZONE>();
            w.keepouts[board.get()] = { tracks != 0, vias != 0 };
            auto s = std::make_unique<SOLID>();
            s->SetLayers( layer < 0 ? PNS_LAYER_RANGE( 0, w.layers - 1 ) : PNS_LAYER_RANGE( layer ) );
            s->SetNet( nullptr );
            s->SetShape( new SHAPE_SIMPLE( SHAPE_LINE_CHAIN( p, true ) ) );
            s->SetIsCompoundShapePrimitive();
            s->SetRoutable( false );
            s->SetParent( board.get() );
            w.owned.push_back( std::move( board ) );
            w.items.push_back( std::move( s ) );
        }
        else if( aWord == "vialayers" )
        {
            in >> w.viaTop >> w.viaBottom;
            w.viaTop = onBoard( w.viaTop );
            w.viaBottom = std::min( w.viaBottom, w.layers - 1 );
        }
        else if( aWord == "pour" )
        {
            double width;
            int    count;
            in >> width >> count;
            m_minWidth = nm( width );
            m_pour = std::make_unique<SHAPE_POLY_SET>();
            m_cuts = std::make_unique<SHAPE_POLY_SET>();
            m_bars.clear();
            m_pour->AddOutline( SHAPE_LINE_CHAIN( points( in, count ), true ) );
        }
        else if( aWord == "cut" && m_cuts )
        {
            double r;
            int    count;
            in >> r >> count;
            addShape( *m_cuts, points( in, count ), nm( r ) );
        }
        else if( aWord == "bar" )
        {
            double r;
            in >> r;
            m_bars.push_back( { nm( r ), points( in, 2 ) } );
        }
        else if( aWord == "place" )
        {
            int place, layer, count;
            in >> place >> layer >> count;
            auto shape = std::make_unique<SHAPE_SIMPLE>( SHAPE_LINE_CHAIN( points( in, count ), true ) );
            w.areas.push_back( { place, layer, shape->BBox(), std::move( shape ) } );
        }
        else if( aWord == "families" )
        {
            in >> w.families >> w.places;
            if( !in || w.families < 1 || w.families > 64 || w.places < 0 || w.places > 255 )
                w.families = w.places = 0;
            w.gaps.assign( (size_t) w.layers * w.states() * w.states(), w.clearance );
            w.rims.assign( (size_t) w.layers * w.states(), w.edge );
            for( WORLD::AREA& area : w.areas )
                if( area.place < 1 || area.place > w.places )
                    area.place = 0;
        }
        else if( aWord == "kin" )
        {
            int net, tracks, vias;
            in >> net >> tracks >> vias;
            if( w.isState( 0, 0, tracks ) && w.isState( 0, 0, vias ) )
                w.kin[net] = { tracks, vias };
        }
        else if( aWord == "member" )
        {
            int item, family;
            in >> item >> family;
            if( w.isState( 0, 0, family ) )
                w.members[item] = family;
        }
        else if( aWord == "gap" )
        {
            int    layer, place, family, otherPlace, other;
            double least;
            in >> layer >> place >> family >> otherPlace >> other >> least;
            if( w.isState( layer, place, family ) && w.isState( layer, otherPlace, other ) )
            {
                const int a = w.state( place, family ), b = w.state( otherPlace, other ), n = w.states();
                w.gaps[( layer * n + a ) * n + b] = w.gaps[( layer * n + b ) * n + a] = nm( least );
            }
        }
        else if( aWord == "rim" )
        {
            int    layer, place, family;
            double least;
            in >> layer >> place >> family >> least;
            if( w.isState( layer, place, family ) )
                w.rims[layer * w.states() + w.state( place, family )] = nm( least );
        }
        else if( aWord == "edge" )
        {
            std::vector<VECTOR2I> p = points( in, 2 );
            auto                  board = std::make_unique<BOARD_ITEM>( PCB_SHAPE_T );
            board->m_layer = Edge_Cuts;
            auto s = std::make_unique<SOLID>();
            s->SetLayers( PNS_LAYER_RANGE( 0, w.layers - 1 ) );
            s->SetShape( new SHAPE_SEGMENT( p[0], p[1], 0 ) );
            s->SetRoutable( false );
            s->SetParent( board.get() );
            w.owned.push_back( std::move( board ) );
            w.items.push_back( std::move( s ) );
        }
        else if( aWord == "size" )
        {
            double track, via, drill, width, gap;
            in >> track >> via >> drill >> width >> gap;
            w.pairGap = nm( gap );
            SIZES_SETTINGS s;
            s.SetClearance( w.clearance );
            s.SetMinClearance( w.clearance );
            s.SetBoardMinTrackWidth( w.minTrack );
            s.SetTrackWidth( nm( track ) );
            s.SetViaDiameter( nm( via ) );
            s.SetViaDrill( nm( drill ) );
            s.SetDiffPairWidth( nm( width ) );
            s.SetDiffPairGap( nm( gap ) );
            s.SetHoleToHole( w.holeToHole );
            s.SetDiffPairHoleToHole( w.holeToHole );
            s.SetDiffPairCopperToHole( w.clearance );
            const int bottom = w.viaBottom < 0 ? w.layers - 1 : w.viaBottom;
            if( w.viaTop > 0 || bottom < w.layers - 1 )
                s.SetViaType( w.viaTop > 0 && bottom < w.layers - 1 ? VIATYPE::BURIED : VIATYPE::BLIND );
            s.AddLayerPair( w.viaTop, bottom );
            m_router->UpdateSizes( s );
        }
        else if( aWord == "mode" )
        {
            std::string mode;
            in >> mode;
            m_settings.SetMode( mode == "walk" ? RM_Walkaround : mode == "mark" ? RM_MarkObstacles : RM_Shove );
            m_settings.SetAllowDRCViolations( false );
        }
        else
            return false;
        return true;
    }

    static void addShape( SHAPE_POLY_SET& aTo, const std::vector<VECTOR2I>& aPoints, int aR )
    {
        if( aPoints.size() == 1 )
            TransformCircleToPolygon( aTo, aPoints[0], aR, ARC_ERROR, ERROR_OUTSIDE );
        else if( aPoints.size() == 2 )
            TransformOvalToPolygon( aTo, aPoints[0], aPoints[1], aR * 2, ARC_ERROR, ERROR_OUTSIDE );
        else
        {
            SHAPE_POLY_SET one;
            one.AddOutline( SHAPE_LINE_CHAIN( aPoints, true ) );
            if( aR > 0 )
                one.Inflate( aR, CORNER_STRATEGY::ROUND_ALL_CORNERS, ARC_ERROR );
            aTo.Append( one );
        }
    }

    std::string poured()
    {
        if( !m_pour )
            return "fail;No area";
        m_pour->Simplify();
        m_cuts->Simplify();
        m_pour->BooleanSubtract( *m_cuts );
        // Necks that are thinner than the least width go away.
        m_pour->Deflate( m_minWidth / 2, CORNER_STRATEGY::CHAMFER_ALL_CORNERS, ARC_ERROR );
        m_pour->Inflate( m_minWidth / 2, CORNER_STRATEGY::ROUND_ALL_CORNERS, ARC_ERROR );
        SHAPE_POLY_SET bars;
        for( auto& [r, ends] : m_bars )
            if( m_pour->Contains( ends[1] ) )
                addShape( bars, ends, r );
        bars.Simplify();
        m_pour->BooleanAdd( bars );
        m_pour->Fracture();
        std::ostringstream& out = m_iface->out;
        for( int i = 0; i < m_pour->OutlineCount(); i++ )
        {
            const SHAPE_LINE_CHAIN& area = m_pour->COutline( i );
            out << ";area " << area.PointCount();
            for( int k = 0; k < area.PointCount(); k++ )
                out << ' ' << mm( area.CPoint( k ).x ) << ' ' << mm( area.CPoint( k ).y );
        }
        m_pour.reset();
        return "ok";
    }

    void addPad( std::istream& in )
    {
        int    id, net, layer, plated, count;
        double drill, r;
        WORLD& w = *m_world;
        in >> id >> net >> layer;
        layer = std::min( layer, w.layers - 1 );
        VECTOR2I at = points( in, 1 )[0];
        in >> drill >> plated >> r >> count;
        std::vector<VECTOR2I> p = points( in, count );
        auto                  board = std::make_unique<PAD>( id );
        board->m_net = w.net( net );
        board->m_pos = at;
        board->m_attrib = !plated ? PAD_ATTRIB::NPTH : drill > 0 ? PAD_ATTRIB::PTH : PAD_ATTRIB::SMD;
        board->m_layer = layer < 0 ? F_Cu : m_iface->GetBoardLayerFromPNSLayer( layer );
        board->m_polygon = std::make_shared<SHAPE_POLY_SET>();
        SHAPE_POLY_SET& area = *board->m_polygon;
        SHAPE*          shape;
        if( count == 1 )
        {
            shape = new SHAPE_CIRCLE( p[0], nm( r ) );
            TransformCircleToPolygon( area, p[0], nm( r ), ARC_ERROR, ERROR_INSIDE );
        }
        else if( count == 2 )
        {
            shape = new SHAPE_SEGMENT( p[0], p[1], nm( r * 2 ) );
            TransformOvalToPolygon( area, p[0], p[1], nm( r * 2 ), ARC_ERROR, ERROR_INSIDE );
        }
        else
        {
            SHAPE_LINE_CHAIN outline( p, true );
            area.AddOutline( outline );
            if( r > 0 )
                area.Inflate( nm( r ), CORNER_STRATEGY::ROUND_ALL_CORNERS, ARC_ERROR );
            shape = new SHAPE_SIMPLE( area.Outline( 0 ) );
        }
        auto s = std::make_unique<SOLID>();
        s->SetLayers( layer < 0 ? PNS_LAYER_RANGE( 0, w.layers - 1 ) : PNS_LAYER_RANGE( layer ) );
        s->SetNet( board->m_net );
        s->SetPos( at );      // before the shape: it moves the shape along
        s->SetShape( shape );
        s->SetParent( board.get() );
        s->SetRoutable( plated != 0 );
        if( drill > 0 )
            s->SetHole( HOLE::MakeCircularHole( at, nm( drill / 2 ), PNS_LAYER_RANGE( 0, w.layers - 1 ) ) );
        w.owned.push_back( std::move( board ) );
        w.items.push_back( std::move( s ) );
    }

    // The item at a point: pads and vias before tracks. While a track is drawn only those of its net.
    ITEM* pick( const VECTOR2I& aAt, int aLayer )
    {
        ITEM*                   best = nullptr;
        std::vector<NET_HANDLE> nets = m_router->GetCurrentNets();
        const ITEM_SET          hits = m_router->QueryHoverItems( aAt, PICK_SLOP );
        for( ITEM* item : hits.CItems() )
        {
            if( !item->OfKind( ITEM::SOLID_T | ITEM::VIA_T | ITEM::SEGMENT_T ) || !item->IsRoutable() )
                continue;
            if( aLayer >= 0 && !item->Layers().Overlaps( aLayer ) )
                continue;
            if( m_router->RoutingInProgress() && std::find( nets.begin(), nets.end(), item->Net() ) == nets.end() )
                continue;
            if( !best || ( best->OfKind( ITEM::SEGMENT_T ) && item->OfKind( ITEM::SOLID_T | ITEM::VIA_T ) ) )
                best = item;
        }
        return best;
    }

    std::string fail()
    {
        std::string why = m_router->FailureReason();
        return "fail;" + ( why.empty() ? std::string( "This does not work here" ) : why );
    }

    void report()
    {
        std::ostringstream& out = m_iface->out;
        if( !m_router->RoutingInProgress() )
            return;
        if( MEANDER_PLACER_BASE* tuner = dynamic_cast<MEANDER_PLACER_BASE*>( m_router->Placer() ) )
        {
            const char* state[] = { "short", "long", "tuned" };
            out << ";length " << mm( tuner->TuningLengthResult() ) << ' ' << state[tuner->TuningStatus()];
        }
        else if( PLACEMENT_ALGO* placer = m_router->Placer() )
        {
            const VECTOR2I end = placer->CurrentEnd();
            const auto     nets = m_router->GetCurrentNets();
            out << ";end " << mm( end.x ) << ' ' << mm( end.y ) << ' ' << placer->CurrentLayer() << ' '
                << placer->IsPlacingVia() << ' ' << ( nets.empty() ? -1 : netId( nets[0] ) );
        }
    }

    std::string move( const VECTOR2I& aAt )
    {
        if( !m_router->RoutingInProgress() )
            return "fail;Nothing is being drawn";
        m_at = aAt;
        m_router->Move( aAt, pick( aAt, m_router->GetCurrentLayer() ) );
        report();
        return "ok";
    }

    std::string start( ROUTER_MODE aMode, std::istream& in )
    {
        int      layer = 0;
        VECTOR2I at = points( in, 1 )[0];
        in >> layer;
        layer = onBoard( layer );
        m_router->StopRouting();
        m_router->SetMode( aMode );
        ITEM*      item = pick( at, layer );
        const bool tuning = aMode != PNS_MODE_ROUTE_SINGLE && aMode != PNS_MODE_ROUTE_DIFF_PAIR;
        if( !item && aMode != PNS_MODE_ROUTE_SINGLE )
            return tuning ? "fail;Click a track first" : "fail;Click a pad or track of the pair first";
        if( tuning && !item->OfKind( ITEM::SEGMENT_T ) )
            return "fail;Click a track, not a pad";
        m_iface->EraseView();
        if( !m_router->StartRouting( at, item, layer ) )
        {
            m_iface->EraseView();
            return fail();
        }
        if( tuning )
            meander( m_meander );
        return move( at );
    }

    void meander( const MEANDER_SETTINGS& aSettings )
    {
        m_meander = aSettings;
        if( MEANDER_PLACER_BASE* tuner = dynamic_cast<MEANDER_PLACER_BASE*>( m_router->Placer() ) )
            tuner->UpdateSettings( aSettings );
    }

    std::string command( const std::string& aWord, std::istream& in )
    {
        if( aWord == "sync" )
        {
            m_router->StopRouting();
            m_router->SyncWorld();
            return "ok";
        }
        if( aWord == "poured" )
            return poured();
        if( !m_router->GetWorld() )
            return "fail;No board";
        if( aWord == "route" ) return start( PNS_MODE_ROUTE_SINGLE, in );
        if( aWord == "pair" ) return start( PNS_MODE_ROUTE_DIFF_PAIR, in );
        if( aWord == "tune" ) return start( PNS_MODE_TUNE_SINGLE, in );
        if( aWord == "tunepair" ) return start( PNS_MODE_TUNE_DIFF_PAIR, in );
        if( aWord == "tuneskew" ) return start( PNS_MODE_TUNE_DIFF_PAIR_SKEW, in );
        if( aWord == "drag" )
        {
            int      layer = 0;
            VECTOR2I at = points( in, 1 )[0];
            in >> layer;
            layer = onBoard( layer );
            m_router->StopRouting();
            ITEM* item = pick( at, layer );
            if( !item || !item->OfKind( ITEM::SEGMENT_T | ITEM::VIA_T ) )
                return "fail;Nothing to drag here";
            return m_router->StartDragging( at, item ) ? move( at ) : fail();
        }
        if( aWord == "meander" )
        {
            double target, least, most, spacing;
            int    single;
            in >> target >> least >> most >> spacing >> single;
            MEANDER_SETTINGS s = m_meander;
            s.m_targetLength = MINOPTMAX<long long int>();
            s.m_targetLength.SetOpt( (long long) ( target * 1e6 ) );
            s.m_targetLength.SetMin( (long long) ( ( target - TUNE_TOLERANCE ) * 1e6 ) );
            s.m_targetLength.SetMax( (long long) ( ( target + TUNE_TOLERANCE ) * 1e6 ) );
            s.m_minAmplitude = nm( least );
            s.m_maxAmplitude = nm( most );
            s.m_spacing = nm( spacing );
            s.m_singleSided = single != 0;
            s.m_cornerStyle = MEANDER_STYLE_CHAMFER;
            meander( s );
            return m_router->RoutingInProgress() ? move( m_at ) : "ok";
        }
        if( aWord == "cancel" )
        {
            m_router->StopRouting();
            m_iface->EraseView();
            return "ok";
        }
        if( !m_router->RoutingInProgress() )
            return "fail;Nothing is being drawn";
        if( aWord == "move" ) return move( points( in, 1 )[0] );
        if( aWord == "putvia" ) m_router->ToggleViaPlacement();
        else if( aWord == "flip" ) m_router->FlipPosture();
        else if( aWord == "undo" ) m_router->UndoLastSegment();
        else if( aWord == "layer" )
        {
            int layer = 0;
            in >> layer;
            m_router->SwitchLayer( onBoard( layer ) );
        }
        else if( aWord == "finish" )
        {
            m_iface->EraseView();
            return m_router->Finish() ? end() : "fail;There is no free way from here";
        }
        else if( aWord == "fix" )
        {
            VECTOR2I at = ( in >> std::ws ).eof() ? m_at : points( in, 1 )[0];
            if( at != m_at )      // the same place again can give another, worse way
                move( at );
            const bool dragging = m_router->GetState() != ROUTER::ROUTE_TRACK;
            m_iface->EraseView();
            // An end item ends the track, also if the track did not get there.
            const bool there = dragging || m_router->Mode() != PNS_MODE_ROUTE_SINGLE || m_router->Placer()->CurrentEnd() == at;
            ITEM*      item = there ? pick( at, m_router->GetCurrentLayer() ) : nullptr;
            const bool done = m_router->FixRoute( at, item, false, false );
            if( done )
                return end();
            if( dragging )
                return "fail;There is no room here";
        }
        else if( aWord == "stop" )
        {
            m_iface->EraseView();
            return end();
        }
        else
            return "fail;Unknown command " + aWord;
        return move( m_at );
    }

    // The changes are in the answer. StopRouting clears the view, which is the same buffer.
    std::string end()
    {
        if( m_router->GetState() == ROUTER::ROUTE_TRACK )
            m_router->Placer()->CommitPlacement();
        const std::string changes = m_iface->out.str();
        m_router->StopRouting();
        m_iface->out.str( "" );
        m_iface->out << changes;
        return "ok;done 1";
    }

    std::unique_ptr<SHAPE_POLY_SET> m_pour, m_cuts;
    std::vector<std::pair<int, std::vector<VECTOR2I>>> m_bars;
    int                     m_minWidth = 0;
    std::unique_ptr<WORLD>  m_world;
    std::unique_ptr<IFACE>  m_iface;
    ROUTING_SETTINGS        m_settings;
    std::unique_ptr<ROUTER> m_router;
    MEANDER_SETTINGS        m_meander;
    VECTOR2I                m_at;
};

int main()
{
    std::ios::sync_with_stdio( false );
    SERVER      server;
    std::string line;
    while( std::getline( std::cin, line ) )
    {
        if( !line.empty() && line.back() == '\r' )
            line.pop_back();
        if( !server.run( line ) )
            break;
    }
}
