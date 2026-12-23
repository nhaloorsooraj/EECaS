// Stand-in for KiCad's board classes. The router only asks them a few questions, so a board here is
// what the workbench sends: pads, vias, tracks and nets. See pns_server.cpp.
#pragma once
#include <memory>
#include <optional>
#include <string>

#include <base_units.h>
#include <core/typeinfo.h>
#include <geometry/shape.h>
#include <geometry/shape_poly_set.h>
#include <layer_ids.h>
#include <padstack.h>
#include <pcb_track_types.h>
#include <wx/wx.h>

class NETCLASS {};
using KIID = int;
inline const KIID niluuid = 0;

enum class EDA_UNITS { MM };
struct UNITS_PROVIDER
{
    UNITS_PROVIDER( const EDA_IU_SCALE&, EDA_UNITS ) {}
};

class NETINFO_ITEM
{
public:
    NETINFO_ITEM( int aCode, const wxString& aName ) : m_code( aCode ), m_name( aName ) {}
    int             GetNetCode() const { return m_code; }
    const wxString& GetNetname() const { return m_name; }

private:
    int      m_code;
    wxString m_name;
};

class BOARD_ITEM
{
public:
    BOARD_ITEM( KICAD_T aType, KIID aId = niluuid ) : m_Uuid( aId ), m_type( aType ) {}
    virtual ~BOARD_ITEM() {}
    KICAD_T      Type() const { return m_type; }
    PCB_LAYER_ID GetLayer() const { return m_layer; }
    virtual bool IsConnected() const { return false; }

    wxString     GetItemDescription( UNITS_PROVIDER*, bool ) const { return {}; }

    KIID         m_Uuid;        ///< the number the workbench gave it
    PCB_LAYER_ID m_layer = F_Cu;

private:
    KICAD_T m_type;
};

class BOARD_CONNECTED_ITEM : public BOARD_ITEM
{
public:
    using BOARD_ITEM::BOARD_ITEM;
    bool          IsConnected() const override { return true; }
    NETINFO_ITEM* GetNet() const { return m_net; }
    NETCLASS*     GetEffectiveNetClass() const { return &m_netclass; }

    NETINFO_ITEM*    m_net = nullptr;
    mutable NETCLASS m_netclass;
};

class PCB_TRACK : public BOARD_CONNECTED_ITEM
{
public:
    PCB_TRACK( int aId, KICAD_T aType = PCB_TRACE_T ) : BOARD_CONNECTED_ITEM( aType, aId ) {}
    bool               HasSolderMask() const { return false; }
    std::optional<int> GetLocalSolderMaskMargin() const { return std::nullopt; }
};

enum class PAD_ATTRIB { PTH, SMD, CONN, NPTH };

class PCB_VIA : public PCB_TRACK
{
public:
    PCB_VIA( int aId ) : PCB_TRACK( aId, PCB_VIA_T ) {}
    std::shared_ptr<SHAPE> GetEffectiveShape( PCB_LAYER_ID, FLASHING ) const { return m_shape; }
    VECTOR2I               GetPosition() const { return m_pos; }

    std::shared_ptr<SHAPE> m_shape;
    VECTOR2I               m_pos;
};

class PAD : public BOARD_CONNECTED_ITEM
{
public:
    PAD( int aId ) : BOARD_CONNECTED_ITEM( PCB_PAD_T, aId ) {}
    PAD_ATTRIB GetAttribute() const { return m_attrib; }
    VECTOR2I   GetPosition() const { return m_pos; }
    bool       FlashLayer( int aLayer ) const { return m_attrib == PAD_ATTRIB::PTH || aLayer == m_layer; }
    const std::shared_ptr<SHAPE_POLY_SET>& GetEffectivePolygon( PCB_LAYER_ID, ERROR_LOC ) const { return m_polygon; }

    PAD_ATTRIB                      m_attrib = PAD_ATTRIB::PTH;
    VECTOR2I                        m_pos;
    std::shared_ptr<SHAPE_POLY_SET> m_polygon;
};

class ZONE : public BOARD_ITEM
{
public:
    ZONE() : BOARD_ITEM( PCB_ZONE_T ) {}
    bool     HasKeepoutParametersSet() const { return true; }
    wxString GetZoneName() const { return {}; }
};

class BOARD;
